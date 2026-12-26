package io.easylinklabs.easylink

import java.io.DataInputStream
import java.io.DataOutputStream
import java.io.File
import java.io.FileOutputStream

// Only the picker/import worker constructs these. A history row never supplies
// a URI, filesystem path, provider grant or file identity to Android.
internal sealed interface MotionOrigin {
    val uri: String
    val name: String
}
internal data class Direct(
    override val uri: String, override val name: String, val device: Long, val inode: Long,
    val size: Long, val modified: Long,
) : MotionOrigin
internal class Copied(
    override val uri: String, override val name: String, val identity: MotionCopy,
) : MotionOrigin

internal interface MotionGrants {
    fun readable(): Set<String>
    val freeSlots: Int
    fun take(uri: String): Boolean
    fun release(uri: String): Boolean
}

// Accessed on ShareBridge's single worker. Store under noBackupFilesDir, not
// the shares cache: closing the activity removes all temporary files.
internal class MotionHistory(private val file: File, private val grants: MotionGrants) {
    private data class State(
        val links: Map<String, List<MotionOrigin>>,
        val owned: Set<String>,
    )
    private var saved: State? = null

    fun resolve(id: String): List<MotionOrigin>? =
        if (key.matches(id)) state().links[id] else null

    // Reconcile with the committed Flutter history, including automatic
    // eviction. Multiple rows can share a grant. Never revoke a grant the
    // app already held for another purpose, e.g. the receive directory.
    fun sync(keep: Set<String>, bind: Map<String, List<MotionOrigin>>): List<String> {
        require(keep.size <= MAX_LINKS && keep.all(key::matches))
        val old = state()
        if (old.links.isEmpty() && old.owned.isEmpty() && bind.isEmpty()) return emptyList()
        val readable = grants.readable().toMutableSet()
        // Prefer the latest selection, then the newest history rows, without
        // letting Android evict arbitrary grants. A pair fits as a unit.
        val managed = old.owned.intersect(readable)
        val budget = grants.freeSlots + managed.size
        val other = readable - managed
        val links = mutableMapOf<String, List<MotionOrigin>>()
        val requested = mutableSetOf<String>()
        for (id in bind.keys + keep) {
            if (id !in keep) continue
            val parts = bind[id] ?: old.links[id]?.takeIf { sources ->
                sources.all { it.uri in readable }
            } ?: continue
            if (parts.size !in 1..2 || parts.any { !valid(it) }) continue
            val extra = parts.map { it.uri }.toSet() - other - requested
            if (requested.size + extra.size > budget) continue
            requested.addAll(extra)
            links[id] = parts
        }
        val pending = requested - readable
        val owned = (managed + pending).toMutableSet()
        // Journal ownership before taking a grant. If Android kills this
        // process mid-update the next sync can clean up incomplete pairs.
        write(State(links.toMap(), owned.toSet()))
        fun releaseUnused(needed: Set<String>) {
            for (uri in owned - needed) {
                if (uri !in readable || grants.release(uri)) {
                    owned.remove(uri)
                    readable.remove(uri)
                }
            }
        }
        releaseUnused(requested)
        for (uri in pending) {
            if (grants.take(uri)) readable.add(uri)
        }
        val complete = links.filterValues { parts -> parts.all { it.uri in readable } }
        releaseUnused(complete.values.flatten().mapTo(mutableSetOf()) { it.uri })
        write(State(complete, owned))
        return complete.keys.toList()
    }

    private fun valid(part: MotionOrigin): Boolean =
        part.uri.startsWith("content://") && part.uri.length in 11..8192 &&
            part.name.length in 1..255 && '/' !in part.name && '\\' !in part.name &&
            part.name != "." && part.name != ".." && '\u0000' !in part.name &&
            when (part) {
                is Direct -> part.size > 0
                is Copied -> part.identity.size > 0
            }

    private fun state(): State {
        saved?.let { return it }
        val empty = State(emptyMap(), emptySet())
        // Discard an incomplete private write after process death.
        File(file.parentFile, "${file.name}.new").delete()
        if (!file.exists()) return empty.also { saved = it }
        val loaded = try {
            DataInputStream(file.inputStream().buffered()).use { input ->
                require(input.readInt() == VERSION)
                val owned = mutableSetOf<String>()
                repeat(input.readInt().also { require(it in 0..MAX_LINKS * 2) }) {
                    owned.add(input.readUTF().also { require(it.startsWith("content://")) })
                }
                val links = mutableMapOf<String, List<MotionOrigin>>()
                repeat(input.readInt().also { require(it in 0..MAX_LINKS) }) {
                    val id = input.readUTF().also { require(key.matches(it)) }
                    links[id] = List(input.readUnsignedByte().also { require(it in 1..2) }) {
                        val uri = input.readUTF()
                        val name = input.readUTF()
                        val part = if (input.readBoolean()) {
                            Direct(uri, name, input.readLong(), input.readLong(), input.readLong(), input.readLong())
                        } else {
                            Copied(uri, name, MotionCopy.read(input))
                        }
                        require(valid(part))
                        part
                    }
                }
                require(input.read() == -1)
                State(links, owned)
            }
        } catch (_: java.io.EOFException) {
            empty
        } catch (_: java.io.UTFDataFormatException) {
            empty
        } catch (_: IllegalArgumentException) {
            empty
        }
        saved = loaded
        return loaded
    }

    private fun write(next: State) {
        if (next == saved) return
        if (next.links.isEmpty() && next.owned.isEmpty()) {
            if (file.exists()) check(file.delete())
        } else {
            val temp = File(file.parentFile, "${file.name}.new")
            try {
                FileOutputStream(temp).use { stream ->
                    val output = DataOutputStream(stream.buffered())
                    output.writeInt(VERSION)
                    output.writeInt(next.owned.size)
                    next.owned.forEach(output::writeUTF)
                    output.writeInt(next.links.size)
                    for ((id, parts) in next.links) {
                        output.writeUTF(id)
                        output.writeByte(parts.size)
                        for (part in parts) {
                            output.writeUTF(part.uri)
                            output.writeUTF(part.name)
                            output.writeBoolean(part is Direct)
                            when (part) {
                                is Direct -> {
                                    output.writeLong(part.device)
                                    output.writeLong(part.inode)
                                    output.writeLong(part.size)
                                    output.writeLong(part.modified)
                                }
                                is Copied -> part.identity.write(output)
                            }
                        }
                    }
                    output.flush()
                    stream.fd.sync()
                }
                check(temp.renameTo(file))
            } finally {
                temp.delete()
            }
        }
        saved = next
    }

    private companion object {
        const val VERSION = 1
        const val MAX_LINKS = 50 * 512
        val key = Regex("[0-9a-f]{32}")
    }
}
