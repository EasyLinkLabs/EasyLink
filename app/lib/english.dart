// English messages keyed by the original Simplified Chinese template.
const englishMessages = <String, String>{
  "音视频": "Audio & Video",
  "音视频设置": "Audio & Video settings",
  "选择共享内容": "Choose what to share",
  "点击电脑或扫码请求共享": "Tap a computer or scan its code to share",
  "请至少选择一项": "Select at least one source",
  "选择摄像头时默认勾选麦克风": "Select the microphone by default when choosing the camera",
  "音视频共享中": "Sharing audio and video",
  "仅摄像头": "Camera only",
  "仅摄像头可用于会议": "Only the camera can be used in meeting apps",
  "仅麦克风可用于会议": "Only the microphone can be used in meeting apps",
  "{0}将继续共享": "Sharing will continue for {0}",
  "等待电脑允许共享{0}": "Waiting for approval to share {0}",
  "正在开启{0}…": "Starting {0}…",
  "共享中": "Sharing",
  "开麦": "Add mic",
  "开视频": "Add video",
  "关视频": "Stop video",
  "挂断": "End",
  "更多": "More",
  "翻转": "Flip",
  "补光灯": "Flashlight",
  "画面镜像": "Mirror video",
  "收起音视频": "Minimize sharing",
  "放大预览": "Expand preview",
  "恢复预览大小": "Restore preview size",
  "会议输出": "Meeting outputs",
  "会议设备授权": "Meeting device permissions",
  "请先关闭虚拟麦克风输出": "Turn off the virtual microphone first",
  "撤销后停止采集声音。": "Revoking access stops audio capture.",
  "这将停止两项共享并断开连接。": "This stops both sources and disconnects.",
  "先开启的{0}用于维持连接，挂断将停止两项共享。":
      "The connection relies on the original {0} session. Ending it stops both sources.",
  "荣耀优先使用 Google 格式的 JPEG。旧机型可尝试「华为」。":
      "Honor uses Google Motion Photo for JPEGs. Try Huawei on older phones.",
  "将保留 HEIC 原图，部分相册可能只显示静态照片。":
      "HEIC is preserved. Some galleries may only show a still.",
  "将保留原音轨，部分相册可能无法播放声音。":
      "The original audio is preserved. Some galleries may play the clip without sound.",
  "实况照片设置": "Motion photo settings",
  "发送方式": "Send mode",
  "无法识别接收设备时，保留原件。": "Keep originals if the receiving device is unknown.",
  "保存到相册": "Save to gallery",
  "直接保存到相册需要 Android 10 或更高版本。请在接收页选择 Pictures 文件夹，再导出副本。":
      "Saving to the gallery requires Android 10 or later. Choose Pictures on the Receive page, then export a copy.",
  "系统相册": "the system gallery",
  "请取消选择 AVIF 照片，或改用安卓格式。": "Deselect AVIF photos or choose an Android format.",
  "保存到系统相册": "Save to gallery",
  "能否播放实况取决于相册对所选格式的支持。":
      "Motion playback depends on whether the gallery supports the selected format.",
  "批量导出实况": "Export motion photos",
  "副本保存在本机，原件和发送列表保持不变。":
      "Copies are saved on this device. Your originals and send list stay unchanged.",
  "正在转换第 {0} 张，共 {1} 张": "Converting photo {0} of {1}",
  "完成当前照片后停止。": "Stopping after this photo.",
  "已保存 {0} 张，失败 {1} 张，未处理 {2} 张。": "{0} saved, {1} failed, {2} unprocessed.",
  "取消后续转换": "Cancel remaining conversions",
  "查看未完成项": "Review unfinished photos",
  "Windows 无法播放此视频。请检查系统是否支持该视频编码，或导出副本。":
      "Windows cannot play this clip. Check support for the video codec or export a copy.",
  "始终保留原件": "Always keep originals",
  "智能适配": "Smart adaptation",
  "每次询问": "Ask every time",
  "指定目标格式": "Choose a target format",
  "按原格式发送，不转换。": "Send the original files without converting them.",
  "按接收设备支持的格式发送。无法确定时保留原件。":
      "Use the receiving device’s preferred format. Keep originals if the format is unknown.",
  "每次发送前选择原件或转换格式。":
      "Choose originals or a conversion format before each transfer.",
  "选择一种格式发送副本，原件保持不变。":
      "Send copies in one format and keep your originals unchanged.",
  "本次发送的实况照片格式": "Motion photo format for this transfer",
  "保留原件": "Keep originals",
  "接收设备推荐": "Recommended by the receiving device",
  "正在准备实况照片…": "Preparing motion photos…",
  "将发送 {0} 张 {1} 格式的副本，原件保持不变。":
      "Sending in {1} format ({0} converted). Originals stay unchanged.",
  "有 {0} 张无法转换，将发送原件。请核对文件列表。":
      "Conversion failed for {0}. Review the originals below.",
  "原件已符合 {0} 格式。": "The originals already match the {0} format.",
  "未获知接收设备支持的格式，将发送原件。":
      "The receiving device’s preferred format is unknown. Sending originals.",
  "实验性格式。请在目标设备上确认能否播放。":
      "Experimental format. Check playback on the receiving device.",
  "每张实况照片包含两个文件。请分批选择，每次最多 512 个文件。":
      "Each Live Photo uses two files. Select up to 512 files per batch.",
  "三星": "Samsung",
  "小米": "Xiaomi",
  "华为": "HUAWEI",
  "荣耀": "HONOR",
  "一加": "OnePlus",
  "从列表移除这两个文件": "Remove both from the list",
  "请在接收页选择可写入的保存文件夹后重试。":
      "Choose a writable folder on the Receive page and try again.",
  "相册选择需要 iOS 14 或 macOS 13 及以上版本。也可以用「文件」选择照片和视频。":
      "Picking from Photos requires iOS 14 or macOS 13 or later. You can also choose the photo and video in Files.",
  "Apple 实况照片需要 JPEG 或 HEIC 原片。AVIF 仅支持导出为动态照片。":
      "Apple Live Photos require a JPEG or HEIC still. AVIF can only be exported as an Android motion photo.",
  "已加入 {0} 个实况配对文件，请在发送前核对。":
      "Added {0} matching Live Photo files. Review them before sending.",
  "从「照片」选择实况照片": "Choose Live Photos from Photos",
  "实况": "Live",
  "含实况": "Includes Live",
  "预览实况原片": "Preview original motion photo",
  "重新选择实况原片": "Choose the original motion photo again",
  "无法再读取「{0}」。请重新选择原片预览，无需发送。":
      "EasyLink can no longer read “{0}”. Choose the original to preview it without resending.",
  "关联这张实况照片？": "Link this motion photo?",
  "所选原片与「{0}」的文件名或大小不同。关联后，这条记录将打开「{1}」。":
      "The name or size differs from “{0}”. Linking will make this entry open “{1}”.",
  "仅本次预览": "Preview once",
  "关联并预览": "Link and preview",
  "选择原片": "Choose original",
  "请选择「{0}」对应的原片。易连会记住这次选择，方便下次直接预览，无需重新发送。":
      "Choose the original for “{0}”. EasyLink will remember your choice for future previews. You don’t need to send it again.",
  "未能保留原片访问权限，下次可能需要重新选择。":
      "EasyLink couldn’t retain access to the original. You may need to choose it again next time.",
  "请选择一张实况照片，或配套的照片和视频。":
      "Choose one motion photo or its matching photo and video.",
  "实况照片": "Motion photo",
  "配对照片和视频": "Pair photo and video",
  "预览和导出实况照片": "Preview and export motion photo",
  "请允许易连访问「照片」后重试。": "Allow EasyLink to access Photos and try again.",
  "此设备暂不支持该实况照片格式。": "This device does not support this motion photo format.",
  "无法处理实况照片。请确认文件完整，并检查访问权限和剩余空间。":
      "Could not process the motion photo. Check the files, permissions and free space.",
  "文件 → 浏览 → 我的 iPhone → EasyLink": "Files → Browse → On My iPhone → EasyLink",
  "接收文件夹": "your receiving folder",
  "实况照片已添加到「照片」。": "Live Photo added to Photos.",
  "添加到「照片」": "Add to Photos",
  "导出格式": "Export format",
  "导出照片和 MOV 两个配对文件。原件保持不变。":
      "Save a photo and its paired MOV. The originals stay unchanged.",
  "导出为单个动态照片文件。原件保持不变。":
      "Save a single motion photo. The originals stay unchanged.",
  "导出副本": "Export a copy",
  "此设备无法播放这段实况视频。仍可尝试导出副本。":
      "This device cannot play the clip. You can still try exporting a copy.",
  "正在准备预览": "Preparing preview",
  "播放实况": "Play motion",
  "查看详情": "View details",
  "原文件不可用": "Original file unavailable",
  "重新发送": "Send again",
  "打开文件": "Open file",
  "查看文件列表": "View files",
  "传输详情": "Transfer details",
  "保存位置": "Saved in",
  "平均速度": "Average speed",
  "传输耗时": "Duration",
  "传输时间": "Time",
  "文件大小": "File size",
  "已完成": "Completed",
  "对方设备": "Device",
  "传输状态": "Status",
  "清除失效的接收记录": "Clear missing received files from history",
  "批量选择": "Select records",
  "全选": "Select all",
  "已选 {0} 项": "{0} selected",
  "未发现失效的接收记录": "No missing received files found",
  "仅删除传输记录，保留原文件。": "Only history entries will be deleted. Files will be kept.",
  "删除 {0} 条记录？": "Delete {0} records?",
  "删除记录": "Delete record",
  "已复制路径": "Path copied",
  "无法打开文件，请在文件夹中查看。": "Could not open the file. View it in its folder.",
  "{0} 秒": "{0} s",
  "正在保存文件…": "Saving files…",
  "存储管理": "Storage management",
  "完成": "Done",
  "传输中断": "Transfer interrupted",
  "发送完成": "Sent",
  "接收完成": "Received",
  "请用原设备重新发送同一文件。": "Resend the same file from the original device.",
  "未完成接收": "Incomplete downloads",
  "仅清理闲置缓存和日志，保留原文件及已接收文件。":
      "Only unused cache and logs are cleared. Originals and received files are kept.",
  "诊断日志": "Diagnostic logs",
  "过期安装包": "Expired installers",
  "发送临时文件": "Temporary outgoing files",
  "{0} 小时": "{0} hours",
  "续传缓存保留时间": "Keep resume data for",
  "清理": "Clear",
  "请选择保存位置": "Choose where to save the installer",
  "下载安装包": "Download installer",
  "可在易连内下载并核对文件。未验证发布者，请手动安装。":
      "Download and check the file in EasyLink. Publisher unverified. Install manually.",
  "请先结束传输和共享。核验更新签名后打开安装程序，Windows 可能提示未知发布者。":
      "Finish transfers and sharing first. After update signature verification, setup will open. Windows may warn about an unknown publisher.",
  "安装包已保存，大小和 SHA-256 已核对。未验证发布者，请确认来源后手动安装。":
      "Installer saved. Size and SHA-256 match. Publisher unverified. Confirm the source before installing manually.",
  "默认通信输出仍是 VB-CABLE。请在「更多声音设置 → 播放」中右键耳机或音箱，设为默认通信设备。":
      "Communications still use VB-CABLE. In More sound settings → Playback, right-click your speakers or headphones and set them as the default communications device.",
  "默认播放输出是 VB-CABLE。请将 Windows 输出切换到耳机或音箱。":
      "Playback uses VB-CABLE. Select speakers or headphones for Windows sound output.",
  "默认播放输出和默认通信输出均为 VB-CABLE。请将耳机或音箱同时设为默认设备和默认通信设备。":
      "Playback and communications both use VB-CABLE. Set speakers or headphones as both default devices.",
  "将文件拖到这里，或点击选择文件": "Drop files here or click to choose files",
  "在手机右上角设置共享选项。点击电脑或扫码发起请求，核对配对码后在电脑点「允许」。":
      "Adjust sharing settings at the top right. Tap a computer or scan to request sharing. Verify the code and allow on the computer.",
  "点击电脑或扫码请求共享{0}": "Tap a computer or scan to request sharing: {0}",
  "正在建立共享…": "Starting sharing…",
  "取消连接": "Cancel connection",
  "已检测到 VB-CABLE。请在手机「音视频设置 → 用作会议设备」中打开麦克风。":
      "VB-CABLE detected. Turn on Microphone under Audio & Video settings → Use in meeting apps on your phone.",
  "网络自检": "Network check",
  "常见问题": "Common questions",
  "在哪里核对设备？": "How do I verify a device?",
  "进入「设置 → 本机核验码」，按前四组字符核对文件传输身份。音视频配对码只在本次连接期间有效。":
      "Go to Settings \u2192 My verification codes and compare the first four groups for file transfers. Media pairing codes expire when the session ends.",
  "在手机页面右上角设置共享选项。点「开始共享」，核对配对码后在电脑点「允许」。":
      "Set sharing options in the upper right on your phone. Tap Start sharing, compare pairing codes and allow on the computer.",
  "在电脑「设置 → 会议设备」安装组件或取消自动接受。仅需预览时，在手机右上角关闭「用作会议设备」。":
      "Manage components and approvals in Settings \u2192 Meeting devices on the computer. For preview only, turn off Use in meeting apps in the top right on your phone.",
  "本机核验码": "My verification codes",
  "当前使用临时身份": "Using a temporary identity",
  "本次音视频配对码": "Media pairing code",
  "连接时生成，断开后失效": "Available during a media session only",
  "连接已断开": "Disconnected",
  "重新查找设备": "Find devices again",
  "断开原因": "Why did it disconnect?",
  "更改在下次共享时生效": "Changes apply the next time you share",
  "关闭后仅在易连中预览": "Turn off for preview in EasyLink only",
  "共享摄像头和麦克风": "Share camera and microphone",
  "未开启": "Off",
  "已连接": "Connected",

  "允许后自动启用已就绪的会议设备": "Ready meeting devices will start when you allow sharing.",
  "在手机上选择「{0}」": "Select \u201c{0}\u201d on your phone",
  "核对配对码": "Compare pairing codes",
  "后台和锁屏时继续共享": "Keep sharing in the background and when locked",
  "正在开启…": "Starting\u2026",
  "摄像头共享中": "Camera sharing is on",
  "麦克风共享中": "Microphone sharing is on",
  "后台共享未开启，请保持易连在前台。": "Background sharing unavailable. Keep EasyLink open.",

  "会议设备尚未就绪，可先在易连中预览。":
      "Meeting devices are not ready. You can still preview in EasyLink.",
  "请求共享{0}": "Request to share {0}",
  "核对配对码后允许。已就绪的会议设备会自动开启。":
      "Check the codes before allowing. Ready meeting devices will turn on automatically.",
  "仅在易连中预览": "Preview in EasyLink only",
  "以后自动接受此手机的{0}": "Automatically accept {0} from this phone next time",
  "允许": "Allow",
  "无法保存自动接受设置": "Could not save automatic approval settings",
  "请在会议软件中选择 {0}": "Select {0} in your meeting app",
  "会议设备": "Meeting devices",
  "允许附近手机发现此电脑": "Let nearby phones find this computer",
  "自动接受": "Automatic approvals",
  "附近发现已关闭": "Discovery is off",
  "等待手机连接": "Waiting for a phone",
  "设置虚拟摄像头": "Set up virtual camera",
  "设置虚拟麦克风": "Set up virtual microphone",
  "请连接同一网络，在电脑上打开易连并允许附近发现。":
      "Join the same network. Open EasyLink on the computer and enable discovery.",
  "等待电脑允许": "Waiting for computer approval",
  "等待手机开始共享": "Waiting for phone to share",
  "核对配对码后开始共享": "Check the pairing codes before sharing",
  "允许这台电脑的应用使用{0}": "Allow apps on this computer to use {0}",
  "开始共享": "Start sharing",
  "下次点此电脑直接共享": "Tap this computer to share directly next time",
  "更多选项": "More options",
  "用作会议设备": "Use in meeting apps",
  "同时共享麦克风": "Also share microphone",
  "同时共享摄像头": "Also share camera",
  "消除回声": "Echo cancellation",
  "自动调节音量": "Automatic volume",
  "停止输出": "Stop output",
  "开启输出": "Start output",
  "共享后可用于这台电脑的会议应用":
      "Sharing makes this available to meeting apps on the computer",
  "请在手机上开启共享": "Start sharing on your phone",
  "停止共享{0}": "Stop sharing {0}",
  "全部断开": "Disconnect all",

  "核对设备指纹": "Verify fingerprint",
  "{0} 个文件 · {1}": "{0} files \u00b7 {1}",
  "仅重传未确认的文件，可能产生副本。": "Retrying unconfirmed files may create duplicates.",
  "仅记住设备，收发仍需确认。": "Remember this device. Transfers still require approval.",
  "信任": "Trust",
  "下载": "Downloads",
  "传输与安全": "Transfers and security",
  "与对方核对设备指纹": "Compare fingerprints with the other device",
  "应用更新": "App updates",
  "故障排查": "Troubleshooting",
  "核验后打开系统安装界面。请勿直接卸载旧版。":
      "After verification, the system installer opens. Keep the current app installed.",
  "更新选项": "Update options",
  "立即更新": "Update",
  "暂时无法检查更新": "Update check unavailable",
  "下载 / EasyLink": "Downloads / EasyLink",
  "与对方「设置 → 高级选项 → 文件传输身份」中的指纹前四组核对，一致后再发送。":
      "Compare the first four groups in Help \u2192 Advanced \u2192 Transfer identity on the other device before sending.",
  "暂未发现设备": "No devices found",
  "二维码": "QR code",
  "网络检查": "Network check",
  "请确认两端连接同一网络。如果电脑无法扫码，请在电脑发送页点扫码图标，再用手机扫描。":
      "Connect both devices to the same network. On a computer without a scanner, tap the QR icon in Send, then scan with this phone.",
  "请等待接收完成": "Wait for the transfer to finish.",
  "新收到的文件会自动复制到所选目录，应用内保留一份。":
      "New files will be copied to this folder. The app keeps the original.",
  "自动另存失败，文件已保留在应用内。请检查目录授权和剩余空间。":
      "Copy failed. The app kept the file. Check folder permissions and free space.",
  "应用内 / EasyLink": "In app / EasyLink",
  "恢复默认位置": "Reset location",
  "高级选项": "Advanced",
  "暂无可信设备": "No trusted devices yet",
  "请在对方的「设置 → 高级选项 → 文件传输身份」中核对指纹。":
      "Check the fingerprint in Help \u2192 Advanced \u2192 Transfer identity on the other device.",
  "已收到 {0} 个文件，可在传输历史中查看。": "Received {0} file(s). See transfer history.",
  "历史选项": "History options",
  "打开保存目录": "Open save folder",
  "文件详情": "File details",
  "删除应用内文件？": "Delete the app copy?",
  "删除": "Delete",
  "已删除应用内文件，传输记录仍保留。": "App copy deleted. History retained.",
  "操作失败，请重试。": "Action failed. Try again.",
  "文件操作": "File actions",
  "1.  接收方进入「接收」，保持易连在前台。":
      "1. Open Receive and keep EasyLink in the foreground.",
  "2.  发送方点「媒体」，选一张照片，点对方设备名。":
      "2. On the sending device, tap Media, pick a photo and tap the recipient.",
  "3.  发送前核对设备。接收方确认发送者和文件后点「接收文件」。":
      "3. Verify the recipient. Check the sender and files before accepting.",
  "在「发送」点刷新。访客网络和部分热点会禁止设备互访，换一个网络再试。":
      "Refresh in Send. Some guest networks and hotspots isolate devices. Try another network.",
  "点「附近设备」旁的扫码图标，扫描接收方的二维码。接收电脑的文件也可点「接收 → 二维码 → 扫码收文件」。":
      "Use the scan icon next to Nearby devices. To scan a computer, open Receive \u2192 Cannot find devices? \u2192 Scan to receive.",
  "电脑接收时点「二维码」。发给手机时，选好文件后点「附近设备」旁的扫码图标。":
      "Tap QR code in Receive. To send to a phone, select files and tap the QR icon next to Nearby devices.",
  "电脑打开易连。手机进入「音视频」，选择麦克风、摄像头或同时共享。":
      "Open EasyLink on the computer. On the phone, open Audio & Video and choose the microphone, camera or both.",
  "手机发送时，点附近设备旁的扫码图标，扫描接收方的二维码。电脑发送时，点同一位置的图标，手机点「接收 → 二维码 → 扫码收文件」。":
      "Tap the QR icon beside Nearby devices. If sending from a computer, scan its code via Receive \u2192 Cannot find devices? \u2192 Scan to receive.",
  "查看传输进度": "View progress",
  "收起进度页": "Minimize transfer",
  "接收文件": "Accept files",
  "附近手机": "Nearby phones",
  "请先处理收件请求": "Respond to the incoming transfer first",
  "此平台暂不支持音视频共享": "Media sharing is unavailable on this platform",
  "传输历史": "Transfer history",
  "可信设备": "Trusted devices",
  "随机换名": "Shuffle",
  "降噪开启": "Noise reduction on",
  "隐私政策": "Privacy policy",
  "深色": "Dark",
  "摄像头设置": "Camera settings",
  "电脑": "Computer",
  "降噪关闭": "Noise reduction off",
  "● 等待接收": "\u25cf Ready to receive",
  "超清": "Full HD",
  "设备": "Devices",
  "使用手机摄像头": "Use phone camera",
  "画质": "Video quality",
  "手机变成电脑摄像头": "Use your phone as a webcam",
  "浅色": "Light",
  "关于 EasyLink": "About EasyLink",
  "开启接收": "Start receiving",
  "已停止接收": "Receiving stopped",
  "外观": "Appearance",
  "流畅": "Smooth",
  "停止接收": "Stop receiving",
  "使用帮助": "Help",
  "其他": "Other",
  "媒体": "Media",
  "请先完成当前操作": "Finish the current action first",
  "通用": "General",
  "请先断开当前连接": "Disconnect first",
  "无法打开浏览器": "Could not open browser",
  "麦克风设置": "Microphone settings",
  "手机变成电脑麦克风": "Use your phone as a microphone",
  "附近电脑": "Nearby computers",
  "环境降噪": "Noise reduction",
  "保存": "Save",
  "无法保存设备名称": "Could not save device name",
  "使用手机麦克风": "Use phone microphone",
  "高清": "HD",
  "参数设置": "Options",
  "文件保存位置": "Save location",
  "传输": "Transfers",
  "设置": "Settings",
  "在线": "Online",
  "已信任": "Trusted",
  "暂无传输记录": "No recent transfers",
  "选择文件，发送给附近设备": "Share with nearby devices",
  "选择文件，或拖到这里": "Choose files or drop them here",
  "将手机变成电脑镜头": "Use your phone as a webcam",
  "让电脑使用手机收音": "Use your phone as a mic",
  "最近传输": "Recent transfers",
  "查看全部": "View all",
  "首页": "Home",
  "切换明暗模式": "Toggle dark mode",
  "共享时调暗屏幕": "Dim display while sharing",
  "手机温度偏高，已请求降低视频码率。请注意散热。":
      "Your device is hot. A lower video bitrate was requested. Let your phone cool down.",
  "发文件": "Send files",
  "检查会议画面": "Check meeting video",
  "检查会议收音": "Check meeting audio",
  "手机已静音": "Phone muted",
  "等待手机电平数据": "Waiting for a phone level reading",
  "手机传来的音量 {0}% ": "Incoming phone level {0}%",
  "先对手机说话。这里测到的是手机声音，会议软件的输入需单独验证。":
      "Speak into your phone. This meter shows the incoming track. Check your meeting input separately.",
  "易连已开启虚拟设备": "Virtual output is on",
  "易连尚未开启虚拟设备": "Virtual output is off",
  "在会议软件中选择 EasyLink Camera。若没有画面，检查相机权限并重新打开会议软件。":
      "Choose EasyLink Camera in the meeting app. For a blank picture, check camera access and reopen the meeting app.",
  "会议麦克风选 CABLE Output，扬声器选耳机。不要选 CABLE Input 或 16ch。在 Windows 声音设置中选择 CABLE Output 并开始麦克风测试。":
      "Choose CABLE Output as the meeting microphone and headphones for playback. Avoid CABLE Input and 16ch. In Windows Sound, select CABLE Output and start the microphone test.",
  "测试系统输入": "Test Windows input",
  "检查访问权限": "Check permissions",
  "Windows 设置 → 隐私和安全性 → 麦克风":
      "Windows Settings \u2192 Privacy & security \u2192 Microphone",
  "设备备注": "Device nickname",
  "无法保存备注，请检查名称或重试。":
      "Could not save the nickname. Check the name and try again.",
  "已跳过文件夹或无法读取的文件。": "Skipped folders or unreadable files.",
  "当前镜头不支持此操作": "This camera does not support that control.",
  "轻点画面对焦": "Tap the preview to focus",
  "恢复自动对焦": "Reset autofocus",
  "近期丢包率 {0}%": "Recent packet loss {0}%",
  "清空续传缓存": "Clear all checkpoints",
  "开启传输通知": "Enable transfer notifications",
  "在通知栏查看进度或取消传输。不开启也能收发文件。":
      "Check progress or cancel a transfer from notifications. Sharing works without them.",
  "已允许通知": "Notifications allowed",
  "通知未开启，可在系统设置中允许通知。":
      "Notifications are off. Allow notifications in system settings.",
  "未完成接收 · {0} 个文件 · {1}": "Incomplete downloads \u00b7 {0} files \u00b7 {1}",
  "等待重连。请用原设备重新选择原文件发送，再确认接收。缓存 24 小时后过期。":
      "Waiting to reconnect. Resend the original files from the same device and approve again. Checkpoints expire after 24 hours.",
  "删除续传缓存": "Delete checkpoints",
  "删除续传缓存？": "Delete checkpoints?",
  "未完成的文件将需要重新传输。已保存的文件不受影响。":
      "Incomplete files will restart from the beginning. Saved files are unaffected.",
  "清理失败，请稍后重试": "Could not clear checkpoints. Try again later.",
  "暂停": "Pause",
  "已复用 {0}": "Reused {0}",
  "继续发送": "Resume transfer",
  "正在暂停…": "Pausing\u2026",
  "已暂停。请在 24 小时内继续，接收方需要再次确认。":
      "Paused. Resume within 24 hours and ask the receiver to approve again.",
  "后台共享已开启，可从通知栏停止。":
      "Background sharing is on. Stop it from the notification.",
  "电脑已同意。确认后将使用{0}，并向这台电脑发送实时内容。":
      "Computer approved. Confirm to stream {0} to this computer.",
  "本次允许后台和锁屏期间继续共享":
      "Continue sharing in the background and while locked for this session",
  "需开启通知。系统可能限制摄像头，退出预览仍会停止。":
      "Requires notifications. Android may limit the camera. Leaving Preview stops sharing.",
  "请先开启通知权限": "Allow notifications first",
  "文件传输 {0}% ": "Transferring {0}% ",
  "取消传输": "Cancel transfer",
  "当前文件 {0} / {1}": "Current file {0} / {1}",
  "平均 {0}/秒 · 剩余 {1} 个": "Average {0}/s \u00b7 {1} remaining",
  "诊断与反馈": "Diagnostics",
  "诊断日志不可用": "Diagnostics unavailable",
  "仅保存在本机，最多 7 天。导出包含版本、时间、错误类别和性能数据，不含文件名、设备名和地址。":
      "Stored locally for up to 7 days. Reports contain versions, times, error categories and metrics. File names, device names and addresses are excluded.",
  "上次进程退出 · {0}": "Last exit \u00b7 {0}",
  "系统内存不足": "Low memory",
  "应用崩溃": "App crash",
  "应用无响应": "Not responding",
  "用户请求停止": "User requested stop",
  "原因未知": "Unknown",
  "清空日志": "Clear logs",
  "导出诊断日志": "Export report",
  "已打开安装程序。请右键点击系统托盘中的 EasyLink 图标，选择「退出」后继续安装。":
      "The installer is open. Right-click EasyLink in the system tray and choose Exit to continue.",
  "已打开安装程序，请按系统提示确认。":
      "Installer opened. Follow the system prompts to confirm.",
  "未获得安装权限。可以重试，或选择仅保存安装包。":
      "Installation permission was not granted. Try again or save the installer only.",
  "无法打开安装程序，请选择仅保存安装包。":
      "Could not open the installer. Choose Save installer only.",
  "操作已取消。": "Cancelled.",
  "请先结束传输和共享。核验通过后将打开系统安装界面。首次可能需要允许易连安装应用，授权后请返回。请勿直接卸载旧版。":
      "Finish transfers and sharing first. After verification, confirm installation in Android. If prompted, allow EasyLink to install apps and return. Do not uninstall your current version.",
  "请先结束传输和共享。核验发布者签名后将打开安装程序，请按系统提示确认。":
      "Finish transfers and sharing first. After publisher verification, follow the installer prompts.",
  "正在核验签名或等待系统确认…":
      "Verifying signature or waiting for system confirmation\u2026",
  "仅保存安装包": "Save installer only",
  "立即更新（{0} MB）": "Update now ({0} MB)",
  "最多选择 512 个文件。": "Select up to 512 files.",
  "卸载组件？": "Uninstall camera?",
  "更新或修复摄像头？": "Update or repair camera?",
  "安装虚拟摄像头？": "Install virtual camera?",
  "{0}Windows 会请求管理员权限，为这台电脑上的所有用户安装 EasyLink Camera。\n\n组件未签名。请核对来源，若系统拦截请取消，不要关闭安全保护。连接获准后会自动开启输出。":
      "{0}Windows will ask for administrator approval to install EasyLink Camera for all users.\n\nThis component is unsigned. Verify its source. If blocked, cancel and keep security protections on. Approved sessions start output automatically.",
  "请先让其他用户停止使用摄像头并退出会议软件。Windows 会请求管理员权限，从整台电脑移除 EasyLink Camera。传文件和预览不受影响。":
      "Ask other users to stop using the camera and close meeting apps first. Windows will ask for administrator approval to remove EasyLink Camera for all users. Transfers and previews will still work.",
  "取消": "Cancel",
  "确认卸载": "Uninstall",
  "继续修复": "Repair",
  "继续安装": "Install",
  "正在检查摄像头组件…": "Checking camera…",
  "请完成 Windows 管理员授权和组件操作。": "Complete the administrator prompt in Windows.",
  "正在开启虚拟摄像头…": "Starting virtual camera…",
  "正在关闭虚拟摄像头…": "Stopping virtual camera…",
  "已开启 · 请在会议软件的摄像头列表中选择 EasyLink Camera。关闭后仍可在易连内预览。":
      "On · Choose EasyLink Camera in your meeting app. Preview stays available when output is off.",
  "暂时无法读取组件状态。": "Cannot read camera status.",
  "此功能需要 Windows 11 x64 和媒体功能包。仍可在易连内预览。":
      "Requires Windows 11 x64 and the Media Feature Pack. Preview is still available.",
  "仅在易连中预览。如需用于会议，请重新配对并在手机上勾选「允许用作电脑摄像头」。":
      "Preview only. Pair again and select “Allow as computer camera” on your phone.",
  "检测到已安装的组件暂不可用。先退出会议软件，再点「更新或修复」。若仍有问题，可卸载组件后重装。":
      "Camera unavailable. Close meeting apps and choose Update or repair. If needed, uninstall and reinstall the component.",
  "安装随易连提供的 EasyLink Camera，需管理员确认。":
      "Install the bundled EasyLink Camera with administrator approval.",
  "未找到可信的组件安装包。请从官网下载并安装完整的 Windows 版易连。":
      "Trusted installer missing. Download the full Windows installer from our website.",
  "组件已安装。配对时在手机勾选「允许用作电脑摄像头」。开会时选 EasyLink Camera。":
      "Installed. Select “Allow as computer camera” on your phone when pairing. Choose EasyLink Camera in meetings.",
  "手机已授权。收到实时画面后可以开启。":
      "Phone permission granted. Start when live video arrives.",
  "开启后，有相机权限的其他应用可使用这路画面。输出为 720p，不含声音。":
      "Other apps with camera permission can access the video. Output is 720p without audio.",
  "检测中": "Checking",
  "操作中": "Working",
  "待检测": "Not checked",
  "暂不支持": "Unsupported",
  "已安装": "Installed",
  "缺少安装包": "Installer missing",
  "需要修复": "Repair needed",
  "未安装": "Not installed",
  "虚拟摄像头": "Virtual camera",
  "关闭虚拟摄像头": "Stop virtual camera",
  "取消开启": "Cancel start",
  "更新或修复": "Update or repair",
  "安装虚拟摄像头": "Install virtual camera",
  "开启虚拟摄像头": "Start virtual camera",
  "检查相机权限": "Camera permissions",
  "卸载组件": "Uninstall",
  "重新检查": "Check again",
  "易连 {0}": "EasyLink {0}",
  "无法确认安全存储写入": "Secure write could not be verified",
  "安全存储中的本机身份已变更": "Device identity changed in secure storage",
  "文件服务不可用": "File service unavailable",
  "文件身份不可用": "Transfer identity unavailable",
  "请填写 1 到 32 个字符，去掉换行或隐藏字符。":
      "Use 1–32 characters without line breaks or hidden characters.",
  "未能保存，请检查本机存储空间后重试。": "Cannot save. Check available storage and try again.",
  "移除信任？": "Remove trust?",
  "将不再标记「{0}」。这不会删除已收到的文件。":
      "“{0}” will no longer be marked as trusted. Received files will stay on this device.",
  "移除": "Remove",
  "移除失败，请检查设备安全存储后重试。":
      "Could not remove trust. Check secure storage and try again.",
  "手机": "Phone",
  "平板": "Tablet",
  "笔记本": "Laptop",
  "台式机": "Desktop",
  "本机设置": "Device settings",
  "附近的人会看到": "Visible to nearby devices",
  "设备名称": "Device name",
  "例如，我的手机": "e.g. My phone",
  "请先完成传输并关闭「允许接收文件」，再修改名称和图标。":
      "Finish the transfer and turn off receiving before editing the name and icon.",
  "保存设置": "Save settings",
  "新手指南与自检": "Quick start and checks",
  "文件传输身份": "Transfer identity",
  "本机暂时无法安全保存身份。可继续用临时核对码传文件，暂不保存信任关系。":
      "Secure storage unavailable. Use a temporary verification code. Trust cannot be saved.",
  "本机核对码保存在系统安全存储中。仅在可信网络中开启接收。":
      "Your code is kept in secure storage. Only receive on trusted networks.",
  "查看完整指纹": "Full fingerprint",
  "信任的设备 · {0}": "Trusted devices · {0}",
  "传输成功后可以手动添加。每次收发仍需确认，摄像头和麦克风需另行授权。":
      "Add devices after a successful transfer. Transfers still require confirmation. Camera and microphone access require separate permission.",
  "移除信任": "Remove trust",
  "信任这台设备？": "Trust this device?",
  "请在对方的「本机设置」中核对指纹。仅在确认属于同一台设备后添加。":
      "Compare the fingerprint in Device settings on the other device. Only add it if both match.",
  "仅用于辨认设备。收发文件仍需确认，也不会开启相机或麦克风。":
      "Trust identifies this device. Transfers still need approval. Camera and microphone stay off.",
  "一致，添加信任": "Match and trust",
  "请扫描电脑「让手机扫码接收」显示的二维码。":
      "Scan the QR code under “Send to phone via QR” on the computer.",
  "对方已断开": "Peer disconnected",
  "连接失败。请检查两端在同一网络，在电脑上重新生成二维码。":
      "Connection failed. Join the same network and generate a new QR code on the computer.",
  "请连接局域网": "Connect to a local network",
  "请选择普通文件夹。": "Choose a regular folder.",
  "请选择临时目录以外的普通文件夹。": "Choose a folder outside temporary storage.",
  "文件过多，请分批发送。": "Too many files. Send in batches.",
  "文件夹中包含链接，请移除链接后再试。": "Remove links from the folder and try again.",
  "文件名包含不支持的字符。": "Unsupported characters in file name.",
  "文件夹是空的。": "This folder is empty.",
  "隐藏提示，可在本机设置中找回": "Hide tip. Reopen in Device settings.",
  "请在系统设置中找到易连，检查应用权限。": "Check permissions for EasyLink in system settings.",
  "在应用设置中检查易连能否使用 Wi-Fi。扫码或共享画面才需要相机权限，共享声音才需要麦克风权限。":
      "Check Wi-Fi access for EasyLink. Camera access is needed for scanning or sharing video. Microphone access is needed for sharing sound.",
  "在设置中允许易连访问「本地网络」。只在扫码时需要相机权限。":
      "Allow Local Network access in Settings. Camera access is only needed to scan codes.",
  "在 Windows 防火墙中允许易连访问可信的专用网络。请保持防火墙开启。":
      "Allow EasyLink on trusted private networks in Windows Firewall. Keep the firewall on.",
  "在「系统设置 → 隐私与安全性 → 本地网络」允许易连访问。若防火墙询问，请允许传入连接。":
      "Allow access in System Settings → Privacy & Security → Local Network. Allow incoming connections if prompted.",
  "请检查易连的本地网络权限。": "Check local network permissions for EasyLink.",
  "先把两台设备连起来": "Connect two devices",
  "两端都装好并打开易连，连接同一个可信的 Wi-Fi 或热点。电脑也可以接同一路由器的网线。":
      "Open EasyLink on both devices and join the same trusted Wi-Fi or hotspot. A computer can use Ethernet on the same router.",
  "文件传输组件已加载": "Transfer engine loaded",
  "未加载文件传输组件。请从官网下载对应系统的完整安装包。":
      "Transfer engine missing. Get the full installer for your system from our website.",
  "正在读取本机网络…": "Checking network…",
  "已找到本机局域网地址。能否连到对方，还要看网络是否允许设备互访。":
      "Local address found. Your network must allow devices to communicate.",
  "未找到常用的局域网地址。请检查 Wi-Fi、热点或网线后重试。":
      "No local address found. Check Wi-Fi, hotspot or Ethernet.",
  "无法读取本机网络。请检查系统网络权限后重试。": "Network unavailable. Check network permissions.",
  "重新检查网络": "Check network again",
  "打开应用设置": "Open app settings",
  "试发一个文件": "Try sending a file",
  "1.  接收方打开「允许接收文件」，保持易连在前台。":
      "1. Turn on “Allow incoming files” on the receiver. Keep EasyLink open.",
  "2.  发送方点「选择文件」，选一张照片，点对方设备名。":
      "2. On the sender, choose Select files, pick a photo and tap the other device.",
  "3.  双方核对四组字符。一致后点「发送」，接收方确认文件再点「接收」。":
      "3. Compare all four groups of characters. If they match, tap Send. Check the files and tap Receive on the other device.",
  "找不到对方？": "Can't find the other device?",
  "回到「文件互传」点「找不到设备？」重新查找。访客网络和部分热点会禁止设备互访，换一个网络再试。":
      "In Files, tap “Device missing?” and search again. Some hotspots and guest networks isolate devices. Try another network.",
  "选好文件后点「扫码发送」，扫描接收方的收件码。接收电脑的文件时，先允许接收，再点「扫码收文件」。":
      "Select files and tap Scan to send. Scan the receiving code. To receive from a computer, enable receiving and tap Scan to receive.",
  "电脑接收时点「显示收件码」，让手机扫码发送。电脑发给手机时，选好文件后点「让手机扫码接收」。":
      "To receive, show your receiving code for the phone to scan. To send, select files and choose Send to phone via QR.",
  "用安卓手机当摄像头或麦克风": "Use Android as a camera or microphone",
  "两端进入「音视频预览」。电脑点「允许手机配对」，手机点「查找电脑」。只用麦克风可以跳过扫码。":
      "Open Preview on both devices. Click Allow pairing on the computer and Find computers on Android. Audio only does not require scanning.",
  "手机点「开始共享」，核对配对码后在电脑点「允许」。长按电脑头像可重新选择共享选项。":
      "Tap Start sharing. Match the codes and allow on the computer. Long press the computer avatar to change sharing options.",
  "在电脑「设置 → 会议设备」安装组件或取消自动接受。只想预览时，在手机「更多选项」关闭「用作会议设备」。":
      "Manage components and approvals in Settings → Meeting devices. For preview only, turn off Use in meeting apps in More options.",
  "用 iPhone 在 Mac 上开会": "Use iPhone with Mac for meetings",
  "易连的 iPhone 版支持文件互传。兼容的 Mac 可使用苹果「连续互通相机」。两端登录同一 Apple 账户，开启无线局域网和蓝牙，锁定并固定好 iPhone，在会议软件中选择它。":
      "EasyLink on iPhone transfers files. For Continuity Camera, use the same Apple Account on both devices, enable Wi-Fi and Bluetooth, lock and mount your iPhone and select it in the meeting app.",
  "升级或卸载前": "Before updating or uninstalling",
  "先结束共享与传输。系统拦截安装时请保留安全防护。":
      "Stop sharing and finish transfers first. Keep security protections on if installation is blocked.",
  "先把收件箱里的重要文件另存到应用外，打开备份确认可用。先尝试直接升级。遇到签名冲突且仍有唯一副本时，切勿卸载或清除数据。":
      "Save important inbox files outside the app and open the backups to verify them. Try updating in place. If signatures conflict, never uninstall or clear data while the only copy is in the app.",
  "删除应用会丢失应用内数据。先将重要收件另存到易连以外的位置，确认备份能打开。测试包需要开发者签名后安装。":
      "Deleting the app removes its data. Save important files elsewhere and check the copies first. Test builds need developer signing.",
  "退出会议软件。移除摄像头请在「设置 → 会议设备」中点「卸载组件」。用 VB-CABLE 的安装程序移除它。在 Windows 的「已安装的应用」卸载易连会保留这两个组件。":
      "Quit meeting apps. Uninstall the camera in Settings → Meeting devices and use the VB-CABLE installer to remove the audio device. Removing EasyLink in Windows leaves both components installed.",
  "退出会议软件。如果曾启用相机扩展，先在「设置 → 会议设备」中停用。单独安装的麦克风组件请按安装说明移除，再退出易连。":
      "Quit meeting apps. Disable the camera extension in Settings → Meeting devices. Follow the separate microphone removal instructions, then quit EasyLink.",
  "请先备份需要保留的文件。": "Back up files you want to keep.",
  "虚拟摄像头需要 Windows 11 x64 和媒体功能包。":
      "Virtual camera requires Windows 11 x64 and the Media Feature Pack.",
  "摄像头组件已安装。开会时选择 EasyLink Camera。":
      "Camera installed. Select EasyLink Camera in meetings.",
  "摄像头组件不完整。先退出会议软件，再到「设置 → 会议设备」点「更新或修复」。":
      "Camera installation incomplete. Close meeting apps and select Update or repair in Settings → Meeting devices.",
  "摄像头组件未安装。在「设置 → 会议设备」点「安装虚拟摄像头」，需管理员确认。":
      "Camera missing. Choose Install virtual camera in Settings → Meeting devices. Administrator approval required.",
  "找不到可信的摄像头安装包。请从官网安装完整的 Windows 版易连。":
      "Trusted camera installer missing. Install the full Windows app from our website.",
  "已检测到 VB-CABLE。会议麦克风选 CABLE Output，扬声器选耳机。":
      "VB-CABLE detected. Select CABLE Output for the meeting microphone and headphones for playback.",
  "需要 VB-CABLE 标准版。在「设置 → 会议设备」中点「安装虚拟麦克风」，需管理员确认。":
      "Standard VB-CABLE required. In Settings → Meeting devices, choose Install virtual microphone. Administrator approval required.",
  "请将默认输出和默认通信输出改为耳机或扬声器，避免电脑声音传入会议。":
      "Set default playback and communications playback to headphones or speakers to keep desktop audio out of meetings.",
  "虚拟麦克风需要 Windows 11 x64。": "Virtual microphone requires Windows 11 x64.",
  "麦克风组件暂不可用。请在「设置 → 会议设备」查看原因并重新检测。":
      "Microphone unavailable. Open Settings → Meeting devices for details and check again.",
  "{0} 已安装。请在「设置 → 会议设备」检查能否启用。":
      "{0} installed. Check availability in Settings → Meeting devices.",
  "{0} 缺少 macOS 要求的签名或授权。可继续在易连内预览或试听。":
      "{0} lacks the required macOS signature or entitlement. In-app preview remains available.",
  "请在「设置 → 会议设备」中点「启用相机扩展」。":
      "Choose Enable camera extension in Settings → Meeting devices.",
  "需单独安装已签名的 EasyLink Microphone 组件。":
      "Install the signed EasyLink Microphone component separately.",
  "请在系统设置中批准 {0}。": "Approve {0} in System Settings.",
  "请先保存工作，再重启 Mac 完成 {0} 更改。":
      "Save your work and restart your Mac to finish updating {0}.",
  "{0} 需要 macOS 13 或更高版本。": "{0} requires macOS 13 or later.",
  "请在「设置 → 会议设备」重新检查 {0}。": "Check {0} again in Settings → Meeting devices.",
  "无法读取{0}组件状态。请在「设置 → 会议设备」中重新检查。":
      "Cannot read {0} status. Check again in Settings → Meeting devices.",
  "摄像头": "Camera",
  "麦克风": "Microphone",
  "正在检查…": "Checking…",
  "检查会议组件": "Check meeting devices",
  "{0} 个文件": "Files: {0}",
  "{0} 等 {1} 个文件": "{0} and others ({1} total)",
  "已接收": "Received",
  "已发送": "Sent",
  "部分完成": "Partial",
  "未完成": "Incomplete",
  "已取消": "Cancelled",
  "已拒绝": "Declined",
  "附近设备": "Nearby device",
  "部分本机记录已损坏，已跳过。": "Skipped damaged local records.",
  "本机记录已损坏，将从本次传输重新记录。": "History damaged. Starting a new record.",
  "暂时无法读取本机记录，新记录仅在本次使用期间可见。":
      "Cannot read history. New records will only last for this session.",
  "无法更新本机记录。请检查剩余空间和保存权限。":
      "Cannot save history. Check storage and permissions.",
  "全部": "All",
  "全部传输记录": "All transfers",
  "接收": "Receive",
  "接收记录": "Received transfers",
  "发送": "Send",
  "发送记录": "Sent transfers",
  "清空{0}？": "Clear {0}?",
  "只清除这台设备上的记录，不会删除原文件或收件箱里的文件。":
      "Only history on this device will be cleared. Original and inbox files will stay intact.",
  "确认清空": "Clear",
  "已清空{0}，文件仍保留。": "Cleared {0}. Files kept.",
  "未能清空记录，请稍后重试。": "Could not clear history. Try again later.",
  "传输记录": "History",
  "本机记录": "Local history",
  "正在清空…": "Clearing…",
  "清空记录": "Clear history",
  "仅保存在这台设备上，收发各保留最近 {0} 条。":
      "Kept on this device only. Up to {0} recent entries per direction.",
  "正在读取传输记录": "Loading history",
  "还没有传输记录": "No transfers yet",
  "还没有{0}": "No entries in {0}",
  "今天": "Today",
  "昨天": "Yesterday",
  "{0}年{1}月{2}日": "{0}-{1}-{2}",
  "来自 {0}": "From {0}",
  "发往 {0}": "To {0}",
  "已完成 {0}/{1} 个": "{0}/{1} complete",
  "保存位置不可用": "Location unavailable",
  "查看 {0} 个文件": "View files ({0})",
  "已收文件": "Received files",
  "已发文件": "Sent files",
  "文件 → 浏览 → 我的 iPhone → EasyLink → EasyLink":
      "Files → Browse → On My iPhone → EasyLink → EasyLink",
  "找不到已收文件，文件可能已移动、更名或被替换。": "File moved, renamed or replaced.",
  "已复制文件名。": "File name copied.",
  "已复制文件夹路径。": "Folder path copied.",
  "文件已另存到所选位置。": "Saved to selected location.",
  "在「文件」中查找": "Find in Files",
  "知道了": "Got it",
  "无法打开文件夹，请复制路径后在文件管理器中查看。":
      "Cannot open folder. Copy its path into your file manager.",
  "没有可打开此文件的应用，请试试另存为。": "No compatible app. Try Save as.",
  "系统暂不支持预览这个文件，请另存或分享给其他应用。":
      "Preview unavailable. Save or share with another app.",
  "设备剩余空间不足，请清理空间后再试。": "Free up space and try again.",
  "找不到已收文件，请刷新收件箱或让对方重发。":
      "File missing. Refresh Inbox or ask the sender to resend.",
  "无法打开系统保存窗口，请检查系统「文件」应用是否已启用。":
      "Cannot open the save dialog. Check that Files is enabled.",
  "请先完成当前的文件操作。": "Finish the current operation first.",
  "请先完成正在进行的另存操作。": "Finish saving first.",
  "这个位置无法保存，请选择其他文件夹。": "Choose another destination.",
  "保存失败，请检查目标文件夹权限和剩余空间。": "Check folder permissions and free space.",
  "复制失败，请稍后重试。": "Copy failed. Try again later.",
  "暂时无法另存，请检查存储空间和文件权限。": "Check storage and file permissions.",
  "无法打开文件，请试试另存为。": "Cannot open. Try Save as.",
  "暂时无法预览，请试试另存为。": "Preview unavailable. Try Save as.",
  "暂时无法分享，请试试另存为。": "Cannot share. Try Save as.",
  "无法定位文件，请检查保存位置和访问权限。": "Check file location and permissions.",
  "正在处理…": "Working…",
  "打开": "Open",
  "另存为": "Save as",
  "预览": "Preview",
  "分享": "Share",
  "查看位置": "Show location",
  "复制文件名": "Copy file name",
  "打开所在文件夹": "Open folder",
  "复制路径": "Copy path",
  "收件箱": "Inbox",
  "刷新收件箱": "Refresh inbox",
  "{0}\n卸载前，请先将重要文件另存到其他位置。":
      "{0}\nSave important files elsewhere before uninstalling.",
  "文件保存在易连内。卸载前，请先另存重要文件。":
      "Files are stored in EasyLink. Save important ones elsewhere before uninstalling.",
  "正在读取收件箱": "Loading inbox",
  "暂时无法读取收件箱。": "Cannot read inbox.",
  "还没有收到文件。": "No files received yet.",
  "重试": "Retry",
  "{0}年{1}月{2}日 {3}:{4}": "{0}-{1}-{2} {3}:{4}",
  "未能确认扩展状态，请完成系统提示后重新检查。":
      "Follow the system prompts and check the extension again.",
  "请手动打开「系统设置 → 声音 → 输入」。": "Open System Settings → Sound → Input.",
  "请打开「系统设置」，搜索「相机扩展」。": "Search System Settings for camera extensions.",
  "传输已中断。请检查手机连接，再手动开启。":
      "Disconnected. Check your phone connection and restart output.",
  "未能确认设备已关闭，请检查会议软件中的输入。":
      "Could not confirm shutdown. Check your meeting input.",
  "请在浏览器打开 {0}": "Open {0} in your browser.",
  "想用 iPhone 开会？": "Meeting with an iPhone?",
  "兼容的 Mac 可直接使用「连续互通相机」，无需配对易连。":
      "Compatible Macs support Continuity Camera without EasyLink pairing.",
  "两台设备使用同一 Apple 账户，打开无线局域网和蓝牙。把 iPhone 放在 Mac 附近，锁定并固定好手机。":
      "Use the same Apple Account and enable Wi-Fi and Bluetooth on both devices. Lock and mount your iPhone near your Mac.",
  "在会议软件中选择 iPhone 摄像头。只用麦克风时，在 Mac「系统设置 → 声音 → 输入」选择 iPhone。":
      "Choose iPhone in your meeting app. For audio only, select iPhone in System Settings → Sound → Input.",
  "查看 Apple 官方指南": "Apple guide",
  "启用相机扩展？": "Enable camera extension?",
  "停用相机扩展？": "Disable camera extension?",
  "macOS 可能要求你在系统设置中批准 EasyLink Camera。启用扩展不会传输画面，共享获准后会自动开启输出。":
      "macOS may ask you to approve EasyLink Camera in System Settings. Enabling the extension sends no video. Approved sessions start output automatically.",
  "停用后，会议软件将无法选择 EasyLink Camera。请先关闭正在使用它的应用。":
      "Close apps using EasyLink Camera first. It will disappear from meeting apps.",
  "继续启用": "Enable",
  "确认停用": "Disable",
  "仍可在易连中试听。": "You can still monitor audio here.",
  "仍可在易连中预览。": "You can still preview here.",
  "正在检查组件…": "Checking components…",
  "请按 macOS 的提示完成操作。": "Follow the macOS prompts.",
  "正在开启虚拟{0}…": "Starting virtual {0}…",
  "正在关闭虚拟{0}…": "Stopping virtual {0}…",
  "手机已静音。解除静音后，这次通话将恢复声音。": "Phone muted. Unmute to resume audio in this call.",
  "已开启 · 请在会议软件的{0}列表中选择 {1}。":
      "On · Choose {1} under {0} in your meeting app.",
  "当前版本缺少 macOS 要求的签名或授权，无法使用虚拟{0}。{1}":
      "This build lacks macOS signing or entitlements for virtual {0}. {1}",
  "虚拟{0}需要 macOS 13 或更高版本。{1}": "Virtual {0} requires macOS 13 or later. {1}",
  "尚未安装 EasyLink Microphone。需要单独安装官方签名的麦克风组件。{0}":
      "Install the separately signed EasyLink Microphone component. {0}",
  "首次使用需在 Mac 上启用相机扩展。启用后仍需手机单独授权。{0}":
      "Enable the Mac camera extension first. Phone approval is still required. {0}",
  "请在系统设置中批准 {0}，然后回来点「重新检查」。":
      "Approve {0} in System Settings, then check again.",
  "系统需要重启 Mac 才能完成组件更改。请先保存工作。":
      "Save your work and restart your Mac to finish setup.",
  "组件正在使用中。请关闭其他易连窗口，稍后重新检查。":
      "Component busy. Close other EasyLink windows and check again.",
  "暂时无法确认组件是否可用。请检查易连与组件版本后重试。{0}":
      "Check app and component versions and try again. {0}",
  "组件已就绪。配对时请在安卓手机勾选「允许用作电脑{0}」。":
      "Ready. Allow {0} output on Android when pairing.",
  "手机仅允许预览。请重新配对并在安卓手机勾选「允许用作电脑{0}」。":
      "Preview only. Pair again and allow {0} output on Android.",
  "请先关闭「在电脑上试听」，再开启虚拟麦克风。":
      "Turn off audio monitoring before starting the virtual microphone.",
  "请先在安卓手机上解除静音。": "Unmute on Android first.",
  "正在等待可用的音轨…": "Waiting for audio…",
  "正在等待手机画面…": "Waiting for phone video…",
  "开启后，有麦克风权限的其他应用也能听到手机声音。":
      "Other apps with microphone access may hear your phone.",
  "开启后，有相机权限的其他应用也能使用手机画面。输出不含声音。":
      "Other apps with camera access may see video without audio.",
  "关闭虚拟{0}": "Stop virtual {0}",
  "开启虚拟{0}": "Start virtual {0}",
  "启用相机扩展": "Enable camera extension",
  "打开声音设置": "Sound settings",
  "打开系统设置": "System settings",
  "停用相机扩展": "Disable camera extension",
  "已更新本机名称和图标。": "Device name and icon updated.",
  "已添加信任，可在本机设置中移除。": "Trusted. Remove in Device settings.",
  "未能保存，请检查设备名称和系统安全存储。": "Check the device name and secure storage.",
  "请先完成当前操作，再进入音视频预览。": "Finish the current operation before opening Preview.",
  "打包此文件夹": "Zip this folder",
  "打包为 ZIP 文件？": "Create a ZIP file?",
  "{0}\n\n将包含子文件夹和隐藏文件。请先检查有无隐私内容，并预留足够的临时空间。打包后仍需确认发送。":
      "{0}\n\nSubfolders and hidden files are included. Check for private data and free temporary space. You will confirm before sending.",
  "开始打包": "Create ZIP",
  "无法打包，请检查文件夹是否为空、是否含链接、权限和剩余空间。":
      "Cannot zip folder. Check for empty folders, links, permissions and free space.",
  "无法打开文件选择器，请重试。": "Cannot open file picker. Try again.",
  "请先结束当前操作，再重新添加文件。": "Finish the current operation before adding files.",
  "有 {0} 项未加入。请选择可读取的普通文件，每次最多 512 个。":
      "Skipped {0} items. Select up to 512 readable regular files.",
  "确认发送": "Confirm transfer",
  "与对方屏幕上的收件核对码比一比。四组都相同再发送。":
      "Compare the receiving code on the other screen. Send only if all four groups match.",
  "已核验二维码和设备指纹。请确认下方文件和收件设备。":
      "QR code and device fingerprint verified. Check the files and recipient.",
  "仅重传未获确认的文件。断网时对方可能已收到，请先核对，以免生成副本。":
      "Only unconfirmed files will be resent. Check for copies received before disconnection.",
  "准备发送 {0} 个文件 · {1}": "Files to send: {0} · {1}",
  "收件码已过期，请重新扫码。": "Code expired. Scan again.",
  "接收设备已改变。请重新选择文件并核对设备。":
      "Receiver changed. Select files and check the device again.",
  "已连接 {0}。请在电脑上确认发送，随后在这里核对文件。":
      "Connected to {0}. Confirm on the computer, then review files here.",
  "发现同名设备，但指纹与信任记录不同。请重新核对，无法确认时请取消。":
      "A device with this name has a different fingerprint. Check again. Cancel if unsure.",
  "文件互传": "Files",
  "已停止接收。": "Receiving stopped.",
  "手机摄像头": "Phone camera",
  "手机麦克风": "Phone mic",
  "收起提示": "Dismiss",
  "{0} / {1} · 已完成 {2}/{3} 个": "{0} / {1} · {2}/{3} done",
  "取消发送": "Cancel send",
  "取消接收": "Cancel receive",
  "重传未确认的 {0} 个文件": "Resend unconfirmed files ({0})",
  "让手机重新扫码，重传未确认文件": "Scan again on phone to resend unconfirmed files",
  "重新扫码并重传未确认文件": "Scan again to resend unconfirmed files",
  "查看已收文件": "View received files",
  "已信任的设备": "Trusted device",
  "信任此设备": "Trust device",
  "设备指纹已改变。请重新核对设备并选择要发送的文件。":
      "Fingerprint changed. Check the device and select files again.",
  "尚未选择文件": "No files selected",
  "文件清单": "Selected files",
  "清空列表": "Clear list",
  "移除 {0}": "Remove {0}",
  "松开鼠标添加文件": "Drop to add files",
  "已选 {0} 个文件 · {1}": "Selected: {0} · {1}",
  "当前可在本机整理照片和文档。": "You can organize photos and documents locally.",
  "拖入文件，或点下方按钮选择。": "Drop files here or select them below.",
  "从「照片」或「文件」选取，再点附近的设备。":
      "Pick from Photos or Files, then tap a nearby device.",
  "先选文件，再点附近的设备。": "Choose files, then tap a nearby device.",
  "正在读取…": "Loading…",
  "选择文件": "Select files",
  "继续添加": "Add more",
  "正在打包文件夹…": "Creating ZIP…",
  "添加文件夹（ZIP）": "Add folder (ZIP)",
  "本次运行的默认保存位置": "Save location for this session",
  "每次接收时选择": "Ask each time",
  "保存到这里": "Save here",
  "无法选择文件夹，请检查权限。": "Cannot select folder. Check permissions.",
  "恢复每次选择": "Ask every time",
  "暂时无法收发": "Transfers unavailable",
  "未加载文件传输组件。请安装包含 EasyLink Core 的版本。":
      "Transfer engine missing. Install a build with EasyLink Core.",
  "允许接收文件": "Allow incoming files",
  "正在准备本机身份…": "Preparing device identity…",
  "开启后，附近设备可以找到你": "Turn on to be visible nearby",
  "正在开启接收…": "Starting receiver…",
  "请保持前台，收到文件时逐次确认。": "Keep the app open. Approve each transfer.",
  "已开启，每次收件都需要你同意。": "On. Each transfer needs approval.",
  "收件核对码 · 让发送方核对这四组字符":
      "Receiving code · Compare all four groups with the sender",
  "临时核对码 · 本机无法保存身份，重新开启接收时请再次核对。":
      "Temporary code · Identity cannot be saved. Verify again each time.",
  "显示收件码": "Show receiving code",
  "扫码收文件": "Scan to receive",
  "停止查找": "Stop search",
  "重新查找": "Search again",
  "正在查找": "Searching",
  "正在查找，请在对方设备上开启接收。": "Searching. Enable receiving on the other device.",
  "在同一个 Wi-Fi 或热点下，让对方打开易连并允许接收。":
      "Join the same Wi-Fi or hotspot and enable receiving in EasyLink.",
  "也可以先点设备，再选择文件。": "You can also choose a device first.",
  "点设备名称，核对后发送。": "Select a device and verify it before sending.",
  "同名设备，指纹不同": "Same name, different fingerprint",
  "让手机扫码接收": "Send to phone via QR",
  "扫码发送": "Scan to send",
  "找不到设备？": "Device missing?",
  "收到文件请求": "Incoming files",
  "{0} 想发送 {1} 个文件 · {2}": "{0} wants to send files ({1}) · {2}",
  "指纹与已信任的设备一致，请核对文件。": "Trusted fingerprint matches. Check the files.",
  "请确认认识对方，再接收文件。": "Only accept files from someone you recognize.",
  "发送方核对码  {0}": "Sender code  {0}",
  "对方未提供设备指纹，请仅接收来自可信设备的文件。":
      "No fingerprint provided. Only receive from devices you trust.",
  "文件将保存在应用文档的 EasyLink 文件夹。":
      "Files go to the EasyLink folder in app documents.",
  "接收时选择文件的保存位置。": "Choose a save location when receiving.",
  "拒绝": "Decline",
  "正在接收…": "Receiving…",
  "已停止共享并断开设备。需要预览时请重新配对。":
      "Sharing stopped and device disconnected. Pair again to preview.",
  "请扫描电脑上的音视频配对码。文件收件码不能用于预览。":
      "Scan the computer's media pairing code. Receiving codes are for files only.",
  "配对已过期，请重新生成配对码。": "Pairing expired. Generate another code.",
  "配对失败。请确认两端在同一局域网，允许本地网络访问，再重试。":
      "Pairing failed. Join the same LAN and allow local network access.",
  "请打开系统设置，在「应用」中选择 EasyLink，再进入「权限」。":
      "Open system settings → Apps → EasyLink → Permissions.",
  "正在共享": "Sharing",
  "正在预览": "Previewing",
  "已静音": "Muted",
  "已授权电脑摄像头": "Camera output allowed",
  "已授权电脑麦克风": "Mic output allowed",
  "虚拟摄像头已开启": "Virtual camera on",
  "虚拟麦克风已开启": "Virtual mic on",
  "本机 · {0}": "This device · {0}",
  "已断开": "Disconnected",
  "去设置": "Settings",
  "重新配对": "Pair again",
  "目标电脑 · {0}": "Computer · {0}",
  "安卓手机 · {0}": "Android · {0}",
  "手机切到后台或退出预览会停止共享。重新连接需要再次确认。":
      "Leaving Preview or switching apps on your phone stops sharing. Reconnect to approve again.",
  "可以切到会议软件。隐藏、最小化或关闭易连窗口会断开共享。":
      "Switch to your meeting app freely. Hiding, minimizing or closing EasyLink disconnects sharing.",
  "取消配对": "Cancel pairing",
  "拒绝连接": "Decline connection",
  "停止共享": "Stop sharing",
  "关闭所有输出并停止预览": "Stop all outputs and preview",
  "停止预览": "Stop preview",
  "断开连接": "Disconnect",
  "将手机连接到电脑": "Connect to a computer",
  "在电脑上预览安卓手机": "Preview your Android phone",
  "请先在电脑的音视频预览页点「允许手机配对」。查找电脑无需打开摄像头。":
      "Click Allow pairing in Preview on the computer first. Searching needs no camera access.",
  "配对时，局域网内的手机可以找到这台电脑。核对两端的配对码后，再由你决定是否接收。":
      "Phones on this network can find your computer during pairing. Compare codes before accepting.",
  "音视频配对二维码": "Media pairing QR code",
  "请在安卓手机的音视频预览页点「查找电脑」或「扫码连接」。此码仅可配对一次，2 分钟内有效。":
      "Open Preview on Android and tap Find computers or Scan to connect. Valid once for 2 minutes.",
  "正在连接电脑…": "Connecting to computer…",
  "正在准备配对…": "Preparing pairing…",
  "查找电脑": "Find computers",
  "允许手机配对": "Allow pairing",
  "扫码连接": "Scan to connect",
  "扫码需要相机权限。共享画面或声音还需单独确认。":
      "Scanning requires camera access. Sharing video or audio needs separate approval.",
  "会议设备设置": "Meeting devices",
  "全部检测": "Check all",
  "按需安装，配对后再开启。只传文件、看画面或试听时可跳过。":
      "Install only what you need. Start after pairing. Skip for files and in-app preview.",
  "在会议软件中使用安卓手机": "Use Android in meetings",
  "以下组件按需启用。只在易连里预览或试听，无需安装。":
      "Enable these components as needed. In-app preview needs no extra software.",
  "请逐位核对两端的配对码": "Compare the codes on both screens",
  "号码不一致请立即断开。": "Disconnect immediately if they differ.",
  "允许用作电脑摄像头": "Allow as computer camera",
  "仅本次连接。电脑开启后，有相机权限的其他应用可使用你的画面。仅预览请留空。":
      "For this session only. Other apps with camera permission may see your video when enabled. Leave off for preview only.",
  "预览画质": "Video quality",
  "虚拟摄像头最高 720p": "Virtual camera up to 720p",
  "480p · 网络较慢": "480p · Slow network",
  "720p · 推荐": "720p · Recommended",
  "1080p · 高清": "1080p · HD",
  "提交预览请求": "Request preview",
  "提交请求不会采集画面或声音。电脑同意后，请在这里点「开始共享」。":
      "No capture yet. After the computer accepts, tap Start sharing here.",
  "手机请求预览{0}。声音默认不外放。":
      "Phone requests a preview of {0}. Audio playback is off by default.",
  "手机也已授权用作电脑摄像头。允许预览不会自动开启虚拟摄像头。":
      "Camera output allowed. Accepting does not start the virtual camera.",
  "手机申请用作电脑麦克风。允许预览不会自动开启虚拟麦克风。":
      "Phone requests microphone output. Accepting does not start the virtual microphone.",
  "配对码一致，允许预览": "Codes match, allow preview",
  "电脑已同意。确认后将使用{0}，并向这台电脑发送实时内容。切到后台会停止共享。":
      "Computer accepted. Confirm to send live {0} to this computer. Switching apps stops sharing.",
  "你已允许电脑将画面提供给其他应用。共享后可以单独撤销授权。":
      "You allowed other apps to use video. You can revoke access separately.",
  "你已允许电脑将声音提供给其他应用。撤销麦克风授权会停止手机采集声音。":
      "You allowed other apps to use audio. Revoking stops microphone capture.",
  "配对码一致，开始共享": "Codes match, start sharing",
  "等待电脑确认{0}预览请求，尚未开始采集。":
      "Waiting for approval of {0}. Capture has not started.",
  "等待手机主动开始共享{0}。": "Waiting for phone to share {0}.",
  "等待手机选择摄像头或麦克风。": "Waiting for phone to select camera or microphone.",
  "正在开启{0}，请保持在前台。": "Starting {0}. Keep the app open.",
  "正在建立连接…": "Connecting…",
  "等待第一帧画面…": "Waiting for video…",
  "取消静音": "Unmute",
  "静音": "Mute",
  "撤销麦克风授权": "Revoke mic access",
  "撤销摄像头授权": "Revoke camera access",
  "网络往返 {0} 毫秒 · {1}": "Round trip {0} ms · {1}",
  "{0} {1} 帧{2}{3}": "{0} {1} frames{2}{3}",
  "麦克风已静音": "Microphone muted",
  "麦克风已开启，等待电平数据。": "Mic on. Waiting for levels.",
  "麦克风电平 {0}%": "Mic level {0}%",
  "麦克风电平": "Mic level",
  "在电脑上试听": "Monitor audio on computer",
  "虚拟麦克风正在使用。关闭输出后可戴耳机试听。":
      "Stop virtual mic output before monitoring with headphones.",
  "建议戴上耳机，避免产生回声。": "Use headphones to prevent echo.",
  "切换镜头": "Switch camera",
  "取消镜像": "Disable mirror",
  "开启镜像": "Mirror",
  "关闭补光灯": "Torch off",
  "打开补光灯": "Torch on",
  "关闭摄像头": "Turn off camera",
  "关闭麦克风": "Turn off microphone",
  "点右上方「传文件」可同时收发。退出预览或切到后台会停止共享。已关闭的设备需要重新配对才能开启。":
      "Tap Files at the top right to transfer while sharing. Leaving Preview or switching apps stops sharing. Pair again to restart a disabled device.",
  "有新收件请求，点右上方处理。": "Incoming files. Tap the top right to review.",
  "有新收件请求，请返回文件页处理。": "Incoming files. Return to Files to review.",
  "音视频预览": "Preview",
  "回到预览": "Back to preview",
  "收文件": "Receive files",
  "传文件": "Files",
  "可接收或发送已选文件。打开系统选择器时，手机切到后台会停止共享。":
      "Receive or send selected files. Opening the system picker can put the phone in the background and stop sharing.",
  "摄像头和麦克风": "Camera and microphone",
  "连接超时，请在同一局域网内重新配对。": "Connection timed out. Pair again on the same network.",
  "设备已断开，预览已停止。请确认两端网络后重新连接。":
      "Disconnected. Check both networks and reconnect.",
  "手机已关闭麦克风，共享已结束。": "Phone microphone off. Sharing ended.",
  "找不到可用的局域网连接。请检查手机 Wi-Fi 和本地网络权限。":
      "Check phone Wi-Fi and local network access.",
  "无法开启{0}。请到系统设置允许易连使用{1}，关闭其他占用设备的应用后重试。":
      "Cannot start {0}. Grant EasyLink access to {1} in Settings and close other apps using it.",
  "未能切换设备，已停止共享。请重新连接。":
      "Could not switch devices. Sharing stopped. Reconnect.",
  "对方版本不支持单独撤销，已停止共享。": "Peer cannot revoke separately. Sharing stopped.",
  "已撤销麦克风授权，已停止共享。": "Mic access revoked. Sharing stopped.",
  "未能确认电脑已停止试听，已断开共享。": "Cannot confirm monitoring stopped. Disconnected.",
  "无法试听。请将电脑的声音输出设为耳机或扬声器后重试。":
      "Set computer audio output to headphones or speakers and try again.",
  "预览已结束。": "Preview ended.",
  "设备名称无效": "Invalid device name",
  "请重新配对": "Pair again",
  "配对已结束": "Pairing ended",
  "没找到电脑": "No computers found",
  "选择电脑": "Choose computer",
  "请连接同一网络，并在电脑上打开音视频配对页。也可以扫码连接。":
      "Join the same network and open the pairing screen on your computer. You can also scan a QR code.",
  "配对已断开": "Pairing disconnected",
  "配对失败，请重新连接": "Pairing failed. Reconnect",
  "允许用作电脑麦克风": "Allow as computer microphone",
  "仅本次连接。电脑开启后，有麦克风权限的其他应用可听到声音。只在易连里试听请留空。":
      "For this session only. Apps with microphone permission may hear audio when enabled. Leave off for monitoring only.",
  "声音处理": "Audio processing",
  "自动降噪、消除回声、调节音量": "Automatic noise, echo and volume control",
  "已自定义": "Custom",
  "降噪": "Noise suppression",
  "回声消除": "Echo cancellation",
  "自动增益": "Automatic gain",
  "实际处理效果取决于手机与音频设备。建议戴耳机，避免电脑的声音被手机再次拾取。":
      "Results depend on the phone and audio hardware. Wear headphones to prevent feedback.",
  "检查会议麦克风": "Check meeting mic",
  "首次设置电脑麦克风": "Set up meeting mic",
  "1. 已有 VB-CABLE 时无需重复安装。在「更多声音设置」中确认 CABLE Input 和 CABLE Output 都已启用。":
      "1. Already have VB-CABLE? In More sound settings, enable both CABLE Input and CABLE Output. No reinstall needed.",
  "仅试听可跳过。会议收音需要单独安装第三方非开源软件 VB-CABLE 标准版，按 VB-Audio 的许可使用。":
      "Skip for monitoring only. Meetings require the separate proprietary standard VB-CABLE, under the VB-Audio license.",
  "1. 从官网下载 Windows 标准版并完整解压。核对发布者后，以管理员身份运行 VBCABLE_Setup_x64.exe，点 Install Driver 后重启。若系统拦截请取消。":
      "1. Download and extract the standard Windows package from the vendor. Verify the publisher, run VBCABLE_Setup_x64.exe as administrator, click Install Driver and restart. Cancel if blocked.",
  "2. 打开 Windows 声音设置，确保默认输出和默认通信输出是耳机或扬声器。请勿把电脑声音送到 CABLE Input。":
      "2. In Windows Sound, set both default and communications playback to headphones or speakers. Keep desktop audio off CABLE Input.",
  "3. 点「重新检测」。配对时手机勾选「允许用作电脑麦克风」，电脑关闭试听后点「开启虚拟麦克风」。会议麦克风选 CABLE Output，扬声器选耳机。":
      "3. Check again. Allow computer microphone use on the phone during pairing. Turn off monitoring and start the virtual mic on the PC. Choose CABLE Output as the meeting mic and headphones for playback.",
  "不再使用时，请退出音频应用，通过 VB-CABLE 安装程序移除驱动。卸载易连会保留它。":
      "To remove the driver, close audio apps and run the VB-CABLE installer. Uninstalling EasyLink leaves it installed.",
  "打开 VB-Audio 官网": "VB-Audio website",
  "重新检测": "Check again",
  "正在检测电脑的音频设备…": "Checking audio devices…",
  "正在连接虚拟麦克风…": "Starting virtual mic…",
  "正在关闭虚拟麦克风…": "Stopping virtual mic…",
  "手机已静音。取消静音后将继续向会议传送声音。":
      "Phone muted. Unmuting sends audio to the meeting again.",
  "已开启。请在会议软件的麦克风列表中选择 CABLE Output，扬声器选耳机。":
      "On. Select CABLE Output as your meeting microphone and headphones as speakers.",
  "仅限易连内试听。如需用于会议，请重新配对并在手机上勾选「允许用作电脑麦克风」。":
      "Monitoring only. Pair again and select “Allow as computer microphone” on your phone.",
  "虚拟麦克风需要 Windows 11 x64。易连内试听仍可使用。":
      "Virtual mic requires Windows 11 x64. You can still monitor audio.",
  "请先结束共享，回到「会议设备设置」安装 VB-CABLE 标准版。仅试听可跳过。":
      "Stop sharing and install standard VB-CABLE in Meeting devices. Skip for monitoring only.",
  "会议收音需安装第三方 VB-CABLE 标准版，完成后要重启电脑。":
      "Install standard third-party VB-CABLE for meetings and restart your PC.",
  "无法确认标准版 VB-CABLE 的设备身份或版本。请确认使用标准版并重启电脑后重新检测。":
      "VB-CABLE identity or version unconfirmed. Check the standard edition and restart your PC.",
  "无法核验 VB-CABLE 驱动签名目录。请核对驱动来源，保留 Windows 安全设置。":
      "Cannot verify the VB-CABLE driver catalog. Check its source and keep Windows security enabled.",
  "检测到无法识别的 VB-CABLE 端口。请核对标准版端口名称。":
      "Unknown VB-CABLE port. Check the standard device names.",
  "CABLE Input 的类型不是扬声器。请核对标准版播放设备。":
      "CABLE Input is not a speaker endpoint. Check the standard playback device.",
  "缺少配套端口。请在播放中启用 CABLE Input，在录制中启用 CABLE Output。":
      "Missing port. Enable CABLE Input under Playback and CABLE Output under Recording.",
  "未识别到配套的 CABLE Input 和 CABLE Output。请检查标准版设备是否都已启用。":
      "No matching CABLE Input and CABLE Output. Enable both standard devices.",
  "检测到多组虚拟音频设备。请保留一组已启用的标准版 VB-CABLE 后重新检测。":
      "Multiple devices detected. Keep one standard VB-CABLE pair enabled and check again.",
  "CABLE Input 正在接收电脑的默认声音。为避免把电脑声音传进会议，请将默认输出和默认通信输出改为耳机或扬声器。":
      "Desktop audio is reaching VB-CABLE. Switch default and communications playback to headphones or speakers to keep it out of meetings.",
  "其他应用正在使用 CABLE Input。请关闭占用它的播放应用，再重新检测。":
      "CABLE Input busy. Close other playback apps and check again.",
  "请检查 CABLE Input 是否支持 48 kHz、双声道和独占模式。":
      "Check CABLE Input for 48 kHz stereo and exclusive mode.",
  "音频设备已变化，输出已停止。请重新检测后手动开启。":
      "Audio devices changed. Check again and restart output manually.",
  "缺少插件": "Plugin missing",
  "未加载易连音频插件。请使用 Windows 安装版，或在本地编译时加入该插件。":
      "The EasyLink audio plugin is missing. Use the Windows installer or include the plugin in your local build.",
  "无法使用音频设备。请检查 Windows 声音设置，或安装最新的易连 Windows 版。":
      "Check Windows Sound or install the latest EasyLink for Windows.",
  "已检测到 VB-CABLE。配对时在手机上勾选「允许用作电脑麦克风」。":
      "VB-CABLE detected. Select “Allow as computer microphone” on the phone during pairing.",
  "请先关掉下方的「在电脑上试听」，再开启虚拟麦克风。":
      "Turn off monitoring below before starting the virtual microphone.",
  "请先在手机上取消静音。": "Unmute your phone first.",
  "正在等待手机声音。如果一直没有变化，请检查两端版本并重新配对。":
      "Waiting for phone audio. If this continues, check both versions and pair again.",
  "开启后，其他有麦克风权限的应用也可接收手机声音。请勿将系统或其他应用的输出设为 CABLE Input。":
      "Other apps with microphone permission may hear your phone. Keep system and app playback off CABLE Input.",
  "已就绪": "Ready",
  "使用中": "In use",
  "需要检查": "Check needed",
  "虚拟麦克风": "Virtual microphone",
  "关闭虚拟麦克风": "Stop virtual mic",
  "安装虚拟麦克风": "Install virtual microphone",
  "开启虚拟麦克风": "Start virtual mic",
  "查看安装步骤": "Setup guide",
  "无法启动传输服务": "Cannot start transfers",
  "无法建立安全连接": "Secure connection failed",
  "请在系统设置中找到易连并检查网络权限。": "Check EasyLink network permissions in Settings.",
  "正在检查本机网络…": "Checking local network…",
  "本机有可用于扫码的局域网地址，仍需对方允许接收。":
      "Local address available for QR pairing. The other device must allow incoming files.",
  "未找到适合扫码的本机地址。请检查 Wi-Fi、热点或网线。":
      "No suitable address. Check Wi-Fi, hotspot or Ethernet.",
  "无法读取本机网络，请检查连接和网络权限。": "Check network access and permissions.",
  "1. 两端打开易连，接收方开启「允许接收文件」，保持应用在前台。":
      "1. Open EasyLink on both devices. Turn on Allow incoming files and keep the receiver open.",
  "2. 连到同一路由器或热点。电脑插网线也可以。访客网络或热点可能禁止设备互访，这时扫码也连不上，请换一个网络。":
      "2. Use the same router or hotspot. Ethernet works too. Guest networks and some hotspots block even QR connections. Try another network.",
  "3. 在 Windows 防火墙中允许易连访问专用网络，无需关闭防火墙。":
      "3. Allow EasyLink on private networks in Windows Firewall. Keep the firewall enabled.",
  "3. 在系统设置中确认易连能使用 Wi-Fi 或局域网。部分机型会限制热点下的发现。":
      "3. Allow Wi-Fi or LAN access in Settings. Some phones limit discovery on hotspots.",
  "3. 在系统设置中允许易连访问「本地网络」，再回来查找。":
      "3. Allow Local Network access in Settings and search again.",
  "手机发送时，选好文件点「扫码发送」，扫描接收方的「收件码」。电脑发送时，选好文件点「让手机扫码接收」，手机点「扫码收文件」。":
      "On a phone, select files and tap Scan to send. Scan the receiving code. On a computer, select files and choose Send to phone via QR. Tap Scan to receive on the phone.",
  "关闭": "Close",
  "检查网络": "Check network",
  "未加载文件传输组件，请安装包含 EasyLink Core 的版本。": "Install a build with EasyLink Core.",
  "已暂停连接，请重新扫码。": "Connection paused. Scan again.",
  "请对准一个清晰完整的易连二维码。": "Center a clear, complete EasyLink QR code.",
  "无法验证连接，请重新扫码。": "Verification failed. Scan again.",
  "请从系统设置打开易连的权限页面。": "Open EasyLink permissions in Settings.",
  "正在验证设备": "Verifying device",
  "扫码需要相机权限。请在系统设置中允许易连使用相机，再返回重试。":
      "Allow camera access in Settings to scan, then try again.",
  "无法启动相机，请关闭占用相机的应用后重试。": "Close other apps using the camera and try again.",
  "正在验证设备…": "Verifying device…",
  "请对准另一台设备上的易连二维码。仅在本机识别，不保存画面。":
      "Scan the other EasyLink screen. Images stay on this device and are not saved.",
  "收件码已隐藏": "Receiving code hidden",
  "没有找到可用的局域网地址。请接入 Wi-Fi 或有线网络，允许本地网络访问，再刷新。":
      "No local address. Connect to Wi-Fi or Ethernet, allow local access and refresh.",
  "收件码已过期，请刷新。": "Receiving code expired. Refresh it.",
  "无法生成收件码，请关闭接收后重新开启。": "Cannot create code. Turn receiving off and on again.",
  "在发送手机上选好文件，用易连扫码。接收前仍需你确认。":
      "Choose files on the sending phone and scan with EasyLink. You must still accept the transfer.",
  "切换网络": "Switch network",
  "易连收件码": "EasyLink receiving code",
  "{0} · {1} 秒后过期": "{0} · Expires in {1}s",
  "连接失败时，请切换到与手机同一网络的地址后重扫。":
      "If connection fails, select an address on the same network as the phone and scan again.",
  "收件码": "Receiving code",
  "刷新": "Refresh",
  "已离开此页，请刷新连接码。": "You left this page. Refresh the code.",
  "连接码已过期，请刷新。": "Code expired. Refresh it.",
  "无法生成连接码，请检查局域网和防火墙权限。":
      "Cannot create code. Check LAN and firewall permissions.",
  "在手机上开启「允许接收文件」，点「扫码收文件」。此码仅可使用一次，2 分钟内有效。":
      "Allow incoming files on your phone and tap Scan to receive. Valid once for 2 minutes.",
  "电脑发件连接码": "Computer sending code",
  "扫码后请在这里确认发送。": "Confirm here after scanning.",
  "这不是有效的易连收件码，请扫描接收设备上显示的二维码。":
      "Invalid code. Scan the QR code on the receiving device.",
  "收件码已过期或两端时间不一致。请校准时间并刷新收件码。":
      "Expired code or clock mismatch. Sync clocks and refresh the code.",
  "接收设备信息不一致，请在对方设备上重新生成收件码。":
      "Receiver details differ. Generate a new code on the other device.",
  "无法验证对方设备。请确认两端在同一局域网，对方已开启接收，并尝试切换收件码中的网络。":
      "Cannot verify peer. Check the network and receiving status or switch networks on the code screen.",
  "照片或视频": "Photos or videos",
  "文件": "Files",
  "无法导入所选照片或视频，请重新选择。": "Import failed. Select photos or videos again.",
  "请在「照片」里点分享，选择 EasyLink，或用「文件」选取。":
      "Share to EasyLink from Photos or use Files.",
  "无法读取照片或视频，请确认已下载到本机，或改用「文件」选取。":
      "Download the media to this device first or select it in Files.",
  "暂时无法打开相册，请改用「文件」选取。": "Cannot open Photos. Use Files instead.",
  "最多导入 100 个分享文件，请先清理已选文件。":
      "Up to 100 shared files. Clear your selection first.",
  "分享的文件太大，超过 2 GB 时请在应用内选择文件。":
      "Over 2 GB. Select large files inside EasyLink.",
  "有多次分享正在处理，请稍后重试。": "Processing other shares. Try again later.",
  "无法读取分享的文件，请在原应用重新分享或点「选择文件」。":
      "Cannot read shared files. Share again or tap Select files.",
  "无法导入分享的文件，请重新选择。": "Cannot import shared files. Select again.",
  "无法加入已选文件，请重新选择。": "Cannot add files. Reselect them.",
  "正在检查文件": "Checking files",
  "正在接收": "Receiving",
  "正在发送": "Sending",
  "不到 1 B/s": "Below 1 B/s",
  "预计还需 {0} 秒": "About {0}s left",
  "预计还需 {0} 分钟": "About {0} min left",
  "预计还需至少 1 天": "At least one day left",
  "预计还需 {0} 小时": "About {0} h left",
  "预计还需 {0} 小时 {1} 分钟": "About {0} h {1} min left",
  "正在校验并保存文件…": "Verifying and saving…",
  "等待对方确认保存…": "Waiting for confirmation…",
  "暂时没有新进度，请检查两台设备的网络。": "No progress. Check both connections.",
  "正在查找附近的设备…": "Searching nearby…",
  "一次最多发送 512 个文件，请分批选择。": "Select up to 512 files at once.",
  "正在检查文件…": "Checking files…",
  "传输组件启动失败，请重试。": "Transfer service failed to start. Try again.",
  "传输组件响应异常，请重试。": "Unexpected response. Try again.",
  "已保存 {0}/{1} 个文件。": "Saved {0}/{1} files.",
  "{0} 对方已确认 {1}/{2} 个文件，仅需重传未确认的文件。":
      "{0} Confirmed: {1}/{2}. Resend only unconfirmed files.",
  "对方已确认全部 {0} 个文件，但连接已中断。请与对方核对。":
      "Disconnected after all {0} files were confirmed. Check with the recipient.",
  "没有找到设备。请允许易连访问本地网络，或尝试扫码。":
      "No devices found. Allow local network access or scan a QR code.",
  "无法搜索，请检查局域网权限和网络连接。": "Check local network permissions and connectivity.",
  "无法验证本机身份。请解锁设备，检查易连的安全存储权限后重试。":
      "Cannot verify identity. Unlock device and check secure storage.",
  "无法建立安全连接。请检查设备时间，重新打开易连后再试。":
      "Secure connection failed. Check device time and reopen EasyLink.",
  "设备名称无效。请修改本机名称后再试。": "Invalid device name. Rename this device.",
  "接收服务已中断。请检查网络并重新开启接收。":
      "Receiver interrupted. Check network and restart receiving.",
  "已取消发送。": "Send cancelled.",
  "对方拒绝或停止了接收。请与对方确认后再发送。":
      "Recipient declined or stopped. Confirm before resending.",
  "等待接收确认超时。请让对方打开接收页面后重试。":
      "Approval timed out. Ask the recipient to open EasyLink.",
  "发送超时。请检查两台设备的网络，核对对方已收到的文件后再重试。":
      "Send timed out. Check both connections and confirm which files arrived.",
  "对方正在接收其他文件，请稍后重试。": "Recipient busy. Try later.",
  "对方要求输入 PIN，当前版本暂不支持。请让对方使用易链接收。":
      "PIN requests unsupported. Ask the recipient to use EasyLink.",
  "请求过于频繁，请稍后再试。": "Too many requests. Try later.",
  "文件名不适用于接收设备，请重命名后重新选择。": "Incompatible file name. Rename and select again.",
  "请只选择普通文件，不要选择文件夹或快捷方式。": "Choose regular files only. No folders or links.",
  "无法读取文件。请确认文件仍在原处并允许易连读取，再重新选择。":
      "Check file location and read access. Select again.",
  "文件可能已更改。请重新选择文件后发送。": "File may have changed. Select again.",
  "无法核对接收设备。请重新查找设备或重新扫码。": "Cannot verify receiver. Search or scan again.",
  "所选文件过大，请分批发送。": "Files too large. Send in batches.",
  "对方只接受了部分文件。": "Only some files accepted.",
  "发送中断。请确认两台设备仍在同一网络，并重新核对接收设备和文件。":
      "Send interrupted. Check the network, device and files.",
  "还差 {0} 空间。请清理空间或更换保存位置，再让对方重发。":
      "Free up {0} more or change location. Ask the sender to resend.",
  "发送方已取消传输。": "Sender cancelled.",
  "已取消接收。": "Receive cancelled.",
  "已拒绝接收。": "Declined.",
  "无法保存文件。请检查文件夹权限和剩余空间，再让对方重发。":
      "Cannot save. Check permissions and space, then ask the sender to retry.",
  "文件名不合适，请让对方重命名后再发。": "Ask the sender to rename the file and retry.",
  "同名文件过多，请更换保存位置后让对方重发。":
      "Too many identical names. Change location and retry.",
  "文件未通过完整性检查，未保存该文件。请让对方重新发送。":
      "Integrity check failed. File discarded. Ask the sender to retry.",
  "接收超时。请保持两台设备在线，再让对方重发。": "Receive timed out. Keep devices online and retry.",
  "接收中断。请检查两台设备的网络，再让对方重发未收到的文件。":
      "Receive interrupted. Check both connections and resend missing files.",
  "请核对文件后决定是否接收。": "Review files before accepting.",
  "等待 {0} 确认接收…": "Waiting for {0} to accept…",
  "正在发送 {0}": "Sending {0}",
  "对方已确认 {0} 个文件": "Confirmed files: {0}",
  "已保存 {0}": "Saved {0}",
  "部分文件未收到": "Some files were not received",
  "已收到 {0} 个文件。点「收件箱」即可打开或另存。": "Received: {0}. Open or save from Inbox.",
  "已收到 {0} 个文件。点「收件箱」即可预览、另存或分享。":
      "Received: {0}. Preview, save or share from Inbox.",
  "已保存到 {0}": "Saved to {0}",
  "已收到 {0} 个文件，保存在 {1}": "Received: {0}. Saved in {1}",
  "部分文件未获接收确认。请与对方核对后重试。":
      "Some files unconfirmed. Check with the recipient and retry.",
  "发送完成，对方已接收 {0} 个文件。": "Sent. Files received: {0}.",
  "没有找到设备。请确认两端在同一网络，且对方已开启接收。":
      "No devices found. Check the network and enable receiving.",
  "找到 {0} 台设备，请核对后发送。": "Found: {0}. Verify before sending.",
  "无法选择保存位置，请检查权限并重试。": "Check folder permissions and try again.",
  "请求已失效，请重新发送。": "Request expired. Send again.",
  "正在接收文件…": "Receiving files…",
  "正在取消…": "Cancelling…",
  "请在官网查看本次更新内容。": "See our website for release notes.",
  "已跳过此版本。手动检查可再次查看。": "Skipped. Check manually to review this version.",
  "已是最新版本。": "Up to date.",
  "暂时无法从 GitHub 获取更新。可稍后重试，局域网传输不受影响。":
      "Cannot reach GitHub. Try again later. Local transfers are unaffected.",
  "Windows 安装程序": "Windows installer",
  "可更新至 v{0}": "Update to v{0}",
  "查看更新内容和安装说明": "Release notes and installation",
  "稍后再看": "Later",
  "易连 v{0}": "EasyLink v{0}",
  "版本与更新": "Version and updates",
  "当前版本 v{0}": "Installed v{0}",
  "启动时检查更新": "Check at startup",
  "检查时会访问 GitHub，不发送设备名、文件或传输记录，不会自动安装。":
      "Contacts GitHub without sending your device name, files or history. Updates are never installed automatically.",
  "无法保存偏好，本次修改仅在当前运行时生效。":
      "Could not save. Changes apply to this session only.",
  "检查中…": "Checking…",
  "检查更新": "Check for updates",
  "查看 v{0}": "View v{0}",
  "请在浏览器打开 https://easylinklabs.github.io/EasyLink-Web/":
      "Open https://easylinklabs.github.io/EasyLink-Web/en.html in a browser.",
  "已核对文件和签名并保存。请在传输结束后手动打开安装包。":
      "File and signature verified. Open the installer after transfers finish.",
  "已取消保存。": "Save cancelled.",
  "安装签名与本机不一致，已停止升级。请先把重要收件另存并确认能打开，再阅读官网的换版说明。":
      "Signature mismatch. Update stopped. Export and verify important files before following migration instructions on our site.",
  "无法确认安装包的发布者，已停止升级。": "Publisher unverified. Update stopped.",
  "文件、版本或签名未通过核验，已停止升级。":
      "File, version or signature verification failed. Update stopped.",
  "下载或保存失败，请检查网络和存储空间后重试。":
      "Download or save failed. Check connection and storage.",
  "先将重要收件另存到应用外。下载后会核对文件和本机签名，签名不一致时不能直接覆盖安装。请勿直接卸载旧版。":
      "Back up important files outside EasyLink. Updates require a matching signature. Do not uninstall without verifying backups.",
  "下载后会核对文件和发布者签名，保存后由你决定何时安装。":
      "We check the file and publisher signature. Choose when to install after saving.",
  "此版本未配置发布者证书核验。请通过官网手动下载并核对来源，保留系统安全防护。":
      "No publisher verification configured. Download manually from our website and verify the source. Keep security protections on.",
  "Mac 开发版未经公证，系统可能阻止打开。请先阅读官网说明。":
      "Mac development builds lack notarization. Read our instructions if blocked.",
  "iPhone 开发包未签名，不能直接安装。请查看官网的签名要求。":
      "Unsigned iPhone builds require developer signing. See our website.",
  "正在核验签名或等待保存…": "Verifying signature or waiting to save…",
  "正在下载 {0}%": "Downloading {0}%",
  "取消下载": "Cancel download",
  "跳过此版本": "Skip version",
  "下载并核验（{0} MB）": "Download and verify ({0} MB)",
  "查看官网说明": "Website instructions",
  "安装程序已关闭。若已安装，请保存工作并重启电脑，再打开易连检查设备。请将默认输出和默认通信输出设为耳机或扬声器，以免把电脑声音传进会议。":
      "Installer closed. If installed, save your work, restart and check again. Keep headphones or speakers as default and communications playback to prevent desktop audio leaks.",
  "已取消。仍可在易连里试听。": "Cancelled. Monitoring is still available.",
  "无法下载。请检查网络后重试，或到 VB-Audio 官网查看安装说明。":
      "Download failed. Check your network or visit VB-Audio for instructions.",
  "下载内容与核准的版本不符，已停止。请更新易连或到 VB-Audio 官网核对版本。":
      "Unexpected package. Update EasyLink or check the version at VB-Audio.",
  "无法核实发布者，已停止。请保留系统安全设置，不要运行来源不明的安装程序。":
      "Publisher unverified. Keep security protections on. Do not run unknown installers.",
  "安装程序未能正常完成。请检查可用空间和管理员权限，若系统拦截请保留安全设置。":
      "Setup incomplete. Check space and administrator permissions. Keep security protections on.",
  "需要 Windows 11 x64。其他系统可继续在易连里试听。":
      "Requires Windows 11 x64. Monitoring remains available elsewhere.",
  "正在从 VB-Audio 官网下载…": "Downloading from VB-Audio…",
  "正在核对文件和发布者…": "Checking file and publisher…",
  "请在系统窗口核对发布者并确认授权，再点「Install Driver」。如果系统拦截，请取消并保留安全设置。":
      "Verify the publisher and approve the system prompt. Click Install Driver. Cancel if blocked.",
  "只在易连里试听可跳过。会议收音需要 VB-CABLE 标准版，这是 VB-Audio 提供的第三方非开源软件。个人使用欢迎捐赠，专业使用需按厂商要求取得许可。":
      "Skip for monitoring only. Meetings require standard VB-CABLE, proprietary software from VB-Audio. Personal donations welcome. Professional use requires appropriate licensing.",
  "同意后，易连会从 download.vb-audio.com 下载约 1.3 MB 的安装包，核验后打开 VBCABLE_Setup_x64.exe。":
      "With approval, EasyLink downloads about 1.3 MB from download.vb-audio.com and verifies it before opening VBCABLE_Setup_x64.exe.",
  "安装会添加系统音频设备，需要管理员确认。核对发布者后点「Install Driver」，安装完成后保存工作并重启电脑。若系统拦截，请取消。":
      "Adds system audio devices. Administrator approval required. Verify the publisher, click Install Driver, save your work and restart. Cancel if blocked.",
  "许可与捐赠": "License and donations",
  "正在检测…": "Detecting…",
  "下载并打开安装程序": "Download and open installer",
  "返回查看设备状态": "Back to device status",
  "虚拟摄像头需要 Windows 11 x64 和媒体功能包。仍可在易连内预览。":
      "Virtual camera needs Windows 11 x64 and the Media Feature Pack. Preview still works.",
  "虚拟摄像头正在使用中。请先关闭其他易连实例或正在使用它的应用。":
      "Camera busy. Close other EasyLink instances and camera apps.",
  "视频连接已中断。请确认预览画面正常后重新开启。":
      "Video disconnected. Check preview and restart output.",
  "未找到虚拟摄像头组件，请重新安装组件。": "Camera missing. Reinstall the component.",
  "请在 Windows「隐私和安全性 → 相机」中允许相机访问和桌面应用访问。":
      "Allow camera and desktop app access under Windows Privacy & security → Camera.",
  "无法启动虚拟摄像头。请检查 Windows 相机权限，或重新安装组件。":
      "Camera failed to start. Check permissions or reinstall.",
  "已取消操作，可以继续预览。": "Cancelled. Preview remains available.",
  "找不到可信的安装程序，请从官网下载并重新安装易连。":
      "Trusted installer missing. Reinstall from our website.",
  "操作未完成，请关闭使用相机的应用后重试。": "Close camera apps and try again.",
  "无法检查组件，请重新检查或更新易连。": "Cannot check component. Retry or update EasyLink.",
  "虚拟摄像头意外关闭，请重新开启。": "Virtual camera stopped. Start again.",
  "虚拟摄像头启动失败，请重新检查组件和系统相机权限。":
      "Startup failed. Check camera installation and system permissions.",
  "组件清理未完成。请关闭使用相机的应用后重新检查。":
      "Cleanup incomplete. Close camera apps and check again.",
  "请重新检查虚拟摄像头组件。": "Check the virtual camera again.",
  "请手动打开": "Open manually",
  "Windows 设置 → 系统 → 声音": "Windows Settings → System → Sound",
  "Windows 设置 → 隐私和安全性 → 相机": "Windows Settings → Privacy & security → Camera",
  "声音传输中断，请检查手机连接和麦克风后重新开启。":
      "Audio stopped. Check phone connection and microphone before restarting.",
  "已停止续传，请确认会议软件中的输入状态。": "Stream stopped. Check your meeting input.",
  "发送文件": "Send files",
  "请先关闭虚拟摄像头和会议软件。": "Stop the virtual camera and close meeting apps first. ",
  "只传文件或看预览可以取消。": "Skip for transfers or preview only. ",
  "已编码": "Encoded",
  "已解码": "Decoded",
  "延迟较高": "High latency",
  "延迟稍高": "Moderate latency",
  "连接良好": "Good connection",
  "已保存的指纹 · 连接时验证": "Saved fingerprint · Verified on connection",
  "收件核对码": "Receiving code",
  "语言": "Language",
  "跟随系统": "System default",
  "无法保存语言设置": "Could not save language preference",
};
