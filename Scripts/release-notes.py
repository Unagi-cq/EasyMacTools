#!/usr/bin/env python3
"""Extract the tagged changelog entry and append practical installation notes."""
import re
import sys
from pathlib import Path

tag = sys.argv[1]
if not re.fullmatch(r"v\d+\.\d+\.\d+", tag):
    raise SystemExit("Expected a stable vX.Y.Z release tag")

changelog = Path("CHANGELOG.md").read_text(encoding="utf-8")
entry = re.search(
    rf"^## {re.escape(tag)}(?=\s|$)(?:[^\n]*)\n(.*?)(?=^## |\Z)",
    changelog,
    flags=re.MULTILINE | re.DOTALL,
)
print(f"# EasyMacTools {tag}\n")
print(entry.group(1).strip() if entry else "详见仓库提交记录 / See the repository commit history.")
print("""
## 下载与安装 / Download & install

需要 macOS 13 Ventura 或更新版本。Requires macOS 13+.

| 芯片 / Processor | 安装包 / Package |
| --- | --- |
| Apple Silicon（M 系列） | `arm64.dmg` / `arm64.zip` |
| Intel | `x86_64.dmg` / `x86_64.zip` |

打开 DMG 并将 App 拖入「应用程序」，或解压 ZIP 后移动 App。更新前请退出旧版。
Open the DMG and drag the app to Applications, or extract the ZIP. Quit the old version before replacing it.

两个架构均通过原生 CI 构建、逻辑测试和签名校验；系统授权与窗口切换仍需实际设备验证。
Both architectures are built and tested on native CI runners. System permissions and window switching still require hardware testing.

**签名说明：** 使用 ad-hoc 签名，未经 Apple 公证。请核验来源及校验和；如遇拦截，按 macOS「隐私与安全性」提示操作。
**Signing:** Ad-hoc signed, not notarized. Verify the source and checksum; follow macOS Privacy & Security prompts if blocked.

## 校验下载 / Verify downloads

将 `SHA256SUMS.txt` 与四个安装包下载到同一目录，运行：
Download `SHA256SUMS.txt` and all four packages into one directory, then run:

```bash
shasum -a 256 -c SHA256SUMS.txt
```

基础监控不需要辅助功能权限。精确窗口切换需要辅助功能授权；画面预览需要屏幕录制授权。窗口预览仅在切换时读取并暂存内存，不保存、不上传、不采集音频；部分系统授权后需重启 App。可选切换器使用私有系统 API，可能随 macOS 更新变化。
Monitoring needs no Accessibility access. Precise switching requires Accessibility; previews require Screen Recording. Window preview frames exist only in memory while switching, with no storage, uploads or audio. Relaunch after granting permission if required by macOS. Optional switching uses private system APIs.

按 F1 或 Fn + F1 开始截图。截图需要屏幕录制权限，可在「偏好设置 → 截图」中更换或关闭快捷键。
Press F1 or Fn + F1 to capture. Screenshots require Screen Recording permission. Change or disable the shortcut in Screenshot preferences.

[产品官网 / Website](https://unagi-cq.github.io/EasyMacTools/) · [反馈问题 / Issues](https://github.com/Unagi-cq/EasyMacTools/issues)
""")
