"""Run the two test entry points on a macOS runner and a disposable iPhone."""
from contextlib import ExitStack
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import secrets
import socket
import subprocess
import time


APP = Path(__file__).resolve().parents[2] / 'app'
MAC = APP / 'build/macos/Build/Products/Debug/easylink.app/Contents/MacOS/easylink'
IOS = APP / 'build/ios/iphonesimulator/Runner.app'
SIZE = 1024 * 1024


def require(condition, message):
    if not condition:
        raise RuntimeError(message)


def sim(*args, check=True, timeout=180):
    print(f'simctl {args[0]}', flush=True)
    return subprocess.run(['xcrun', 'simctl', *args], check=check,
                          stdout=subprocess.PIPE, text=True, timeout=timeout).stdout.strip()


def new_iphone():
    devices = json.loads(sim('list', 'devices', 'available', '-j'))['devices']
    for runtime in sorted(devices, reverse=True):
        if '.iOS-' not in runtime:
            continue
        for device in devices[runtime]:
            model = device.get('deviceTypeIdentifier', '')
            if '.iPhone-' in model:
                print(f'Creating fresh {model} on {runtime}', flush=True)
                return sim('create', 'EasyLink-' + secrets.token_hex(5), model, runtime)
    raise RuntimeError('No installed iPhone simulator runtime')


def read(stream, key):
    line = stream.readline(1024)
    require(line.endswith(b'\n'), f'Missing or oversized control message for {key}')
    message = json.loads(line)
    if 'error' in message:
        raise RuntimeError(f'Peer failed while waiting for {key}: {message["error"]}')
    require(key in message, f'Expected {key}')
    return message


def relay(server, session):
    # No shared directories or file copies. Only the peer port and certificate
    # fingerprint go to the sender. Independently compare both reported hashes.
    with ExitStack() as stack:
        streams, peers = {}, {}
        for _ in range(2):
            connection, _ = server.accept()
            stack.enter_context(connection)
            connection.settimeout(180)
            stream = stack.enter_context(connection.makefile('rwb'))
            info = read(stream, 'ready')
            role = info['ready']
            require(role in ('ios', 'macos') and role not in peers and
                    info['session'] == session, 'Unexpected client')
            require(info['size'] == SIZE and re.fullmatch('[0-9a-f]{64}', info['sha256']) and
                    re.fullmatch('[0-9A-F]{64}', info['pin']), f'Bad {role} metadata')
            peers[role], streams[role] = info, stream
            print(f'{role} ready with a {SIZE}-byte file', flush=True)

        def tell(role, data):
            streams[role].write(json.dumps(data).encode() + b'\n')
            streams[role].flush()

        require(peers['ios']['sha256'] != peers['macos']['sha256'], 'Expected distinct files')
        tell('ios', {'pin': peers['macos']['pin']})
        tell('macos', {'pin': peers['ios']['pin']})
        for sender, receiver in [('ios', 'macos'), ('macos', 'ios')]:
            port = read(streams[receiver], 'port')['port']
            require(isinstance(port, int) and 0 < port < 65536, 'Invalid HTTPS port')
            tell(sender, {'port': port})
            acknowledged = read(streams[sender], 'sent')['sent']
            committed = read(streams[receiver], 'received')['received']
            require(acknowledged == committed == peers[sender]['sha256'],
                    f'{sender} -> {receiver}: SHA-256 mismatch')
            print(f'{sender} -> {receiver}: acknowledged and committed {committed}', flush=True)
        return peers


def main():
    bundle = plistlib.loads((IOS / 'Info.plist').read_bytes())['CFBundleIdentifier']
    device = new_iphone()
    require(re.fullmatch('[A-Fa-f0-9-]{36}', device), 'Invalid simulator UUID')
    phone = None
    try:
        sim('bootstatus', device, '-b', timeout=420)
        sim('install', device, str(IOS))
        data = Path(sim('get_app_container', device, bundle, 'data'))
        require(data.is_absolute() and data.is_dir(), 'Missing simulator sandbox')
        with socket.socket() as server:
            server.bind(('127.0.0.1', 0))
            server.listen(2)
            server.settimeout(180)
            session = secrets.token_hex(16)
            port = server.getsockname()[1]
            probe = data / 'Library' / 'Caches' / 'el-apple-probe.json'
            probe.parent.mkdir(parents=True, exist_ok=True)
            with probe.open('x') as stream:
                json.dump({'session': session, 'port': port}, stream)
            print('Starting simulator client; waiting for Dart to consume the one-time probe', flush=True)
            phone = subprocess.Popen(['xcrun', 'simctl', 'launch', '--console', device, bundle],
                                     stdin=subprocess.DEVNULL)
            deadline = time.monotonic() + 240
            while probe.exists():
                require(phone.poll() is None, 'Simulator client exited before Dart startup')
                require(time.monotonic() < deadline, 'Simulator Dart entry did not consume the probe')
                time.sleep(0.5)
            print('Simulator consumed the probe; starting Mac client', flush=True)
            flags = {'EL_TRANSFER_SESSION': session, 'EL_TRANSFER_PORT': str(port)}
            mac = subprocess.Popen([str(MAC)], env={**os.environ, **flags})
            try:
                peers = relay(server, session)
                require(mac.poll() is None, 'Mac app exited unexpectedly')
                # Independently verify the actual Files-visible iOS inbox.
                saved = data / 'Documents' / 'EasyLink' / f'macos-文件-{session[:12]}.bin'
                require(saved.stat().st_size == SIZE and
                        hashlib.sha256(saved.read_bytes()).hexdigest() == peers['macos']['sha256'],
                        'iPhone Documents inbox differs')
            finally:
                if mac.poll() is None:
                    mac.terminate()
                    mac.wait(timeout=15)
        summary = os.environ.get('GITHUB_STEP_SUMMARY')
        if summary:
            with open(summary, 'a', encoding='utf-8') as report:
                print('### EasyLink · HTTPS loopback · iPhone Simulator ↔ macOS', file=report)
                for role, route in [('ios', 'iPhone Simulator → Mac'), ('macos', 'Mac → iPhone Simulator')]:
                    print(f"- {route} · {SIZE} bytes · SHA-256 `{peers[role]['sha256']}`", file=report)
                print('\nBoth senders acknowledged. Both receivers verified saved bytes. '
                      'iOS Documents checked independently. No physical devices or multicast discovery tested.', file=report)
    finally:
        try:
            sim('shutdown', device, check=False)
        finally:
            if phone is not None and phone.poll() is None:
                phone.terminate()
            sim('delete', device)


if __name__ == '__main__':
    main()
