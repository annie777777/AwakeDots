# AwakeDots

[English](#english) · [简体中文](#简体中文)

## English

A floating macOS toolbar to prevent idle sleep, keep a MacBook awake with the lid closed, and lock the screen. Let the display turn off while a build, download, or local task keeps running. Works on battery or AC power.

| Off | Prevent idle sleep | Keep awake with lid closed |
| :---: | :---: | :---: |
| ![Both off](docs/off.png) | ![Sun active](docs/idle.png) | ![Laptop active](docs/lid.png) |

**Can I close the lid without clicking Lock?** Yes. Click the middle laptop icon and wait for it to turn green. The sun alone only prevents idle sleep.

**Lock your Mac before stepping away.** Closing the lid in this mode may leave your session unlocked. Click the lock or press Control + Command + Q and confirm the screen is locked before closing the lid.

### Requirements and settings

- **Build** on macOS with Xcode Command Line Tools. The deployment target is macOS 12. The app interface is currently in Chinese.
- **Idle sleep** uses `caffeinate -i`. No changes to Battery or display timeouts are required.
- **Lock screen** uses a private macOS interface that may change.
- **Closed-lid mode** requires a Mac laptop, support for `pmset -a disablesleep`, and an optional system helper. Installing or updating it requires administrator approval. If macOS blocks the helper, check **System Settings → General → Login Items & Extensions**. The app does not require an external display, charger, keyboard, or mouse. Device policies and macOS updates may affect support. [Background items on Mac](https://support.apple.com/guide/mac-help/mh15189/mac)

> Closed-lid mode has no time limit or low-battery cutoff. Keep the Mac ventilated, connect power for long jobs, and turn this mode off before putting the laptop in a bag. Battery exhaustion, thermal protection, or a restart can still interrupt tasks.

### MacBook settings checklist

Open **Apple menu → System Settings**. AwakeDots can keep tasks running with the display off. You can leave the display timeout at its current value. The times below are optional examples.

| Where to look | What to choose |
| --- | --- |
| Battery → Options → Prevent automatic sleeping on power adapter when the display is off | Leave unchanged for AwakeDots. Enable it only if you also want macOS to prevent idle sleep while plugged in after you quit the app. It does not enable closed-lid mode or apply on battery. |
| Battery → Low Power Mode or Energy Mode | Keep your preferred setting. AwakeDots does not require High Power Mode. |
| Displays | Leave brightness, resolution, and refresh rate as they are. On recent macOS versions the idle display timers are under **Lock Screen**. |
| Lock Screen → Turn display off on battery when inactive | Try **2 minutes** to conserve battery. |
| Lock Screen → Turn display off on power adapter when inactive | Try **5 minutes**. You do not need to select Never. |
| Lock Screen → Require password after screen saver begins or display is turned off | Choose **Immediately** for privacy. Lock explicitly before walking away. |

For closed-lid operation, install the helper and wait for the middle icon to turn green. Menu names and available options vary by model and macOS version. See Apple’s [Battery settings](https://support.apple.com/guide/mac-help/mchlfc3b7879/mac) and [Lock Screen settings](https://support.apple.com/guide/mac-help/mh11784/mac).

### Install

Download and extract the source. If needed, run `xcode-select --install` and wait for it to finish. Open Terminal in the project folder and run the following as your usual user without sudo.

```sh
bash build.sh
open build/AwakeDots.app
```

For idle sleep prevention and locking, you're done. For closed-lid mode, review the [helper](Guard.m) and [installer](install.in), then run the following and approve the macOS prompt.

```sh
bash build/install.command
```

The helper runs as a LaunchDaemon and changes the system-wide sleep setting. It checks the build user's ID and the app signature. **Before upgrading, turn off closed-lid mode and quit the app.** Rebuild and reinstall the matching helper. Everyday toggles require no password.

### Controls

- **Sun** toggles idle sleep prevention. Turning it off also ends closed-lid mode.
- **Laptop** turns on the sun automatically. Click the laptop again to restore the previous sun setting.
- **Lock** keeps the current mode. If both toggles were off, it turns on idle sleep prevention, which stays active after unlocking. It never enables closed-lid mode by itself.

Drag any icon to move the toolbar. It snaps to screen edges. Right-click to quit. The position is saved, and both toggles start off on a normal launch.

### Test your Mac

With the laptop icon green, run the loop below. Close the lid for about 30 seconds, reopen it, then press Control + C.

```sh
while true; do date; sleep 5; done
```

Timestamps should continue roughly every five seconds. If there's a long gap, inspect recent sleep events and the helper status.

```sh
pmset -g log | grep 'Entering Sleep state' | tail -5
launchctl print system/local.awakedots.StayAwake.guard
```

If you see `Clamshell Sleep` at the test time, verify the green icon and helper permissions before relying on closed-lid operation. Reinstall the helper if the app signature changed. Avoid running multiple tools that change system sleep settings. Keeping macOS awake cannot guarantee network access, remote sessions, or third-party app behavior.

### Remove and recover

Turn off closed-lid mode and quit. If you installed the helper, run `bash build/uninstall.command` before removing the build folder. The helper attempts to restore sleep when the app disconnects.

If sleep remains disabled after a crash, check `ioreg -r -c IOPMrootDomain -d 1 | grep SleepDisabled`. Only if the result is Yes and you know AwakeDots left it enabled, run `sudo pmset -a disablesleep 0`.

AwakeDots collects no usage data and makes no network requests. Share the source only. Local builds are tied to the build account and signature.

---

## 简体中文

轻量级 macOS 悬浮工具，一键开启防休眠、合盖运行或锁屏，支持电池供电。

下载大文件、编译项目或运行长任务时，可以让屏幕熄灭，Mac 继续工作。拖动任一图标可移动整条悬浮栏，靠近屏幕边缘时自动吸附。右键退出后，应用会记住位置，下次打开时两个开关默认关闭。

| 默认状态 | 普通防休眠 | 合盖防休眠 |
| :---: | :---: | :---: |
| ![两个开关关闭](docs/off.png) | ![太阳亮起](docs/idle.png) | ![太阳和笔记本都亮起](docs/lid.png) |

**不点锁屏，直接合盖可以吗？** 可以。先点中间的笔记本，等它变绿再合盖。右侧锁屏键是可选的。只有左侧太阳亮起时，合盖仍可能让 Mac 休眠。

**离开电脑时请主动锁屏。** 合盖防休眠不保证锁定账户。建议先开启合盖模式，再点右侧锁或按 ⌃⌘Q，确认已锁定后合盖。

## 使用前提

| 功能 | 需要什么 | 需要调整哪些系统设置 |
| --- | --- | --- |
| 普通防休眠 | 构建目标为 macOS 12 及以上，界面为中文。普通用户即可使用 | 无需更改电池、闲置休眠或显示器关闭时间。屏幕可以熄灭 |
| 锁屏 | 当前系统提供可用的锁屏接口。无需合盖助手 | 建议设置熄屏后立即要求密码，详见下文 |
| 合盖防休眠 | Mac 笔记本、单独安装的后台助手、系统允许修改休眠设置。安装或更新助手时需要管理员授权 | 保持助手可在后台运行。应用本身不要求连接电源、外接显示器或键鼠 |

- **后台权限**：如果安装助手后系统提示后台项目被禁用，在「系统设置 → 通用 → 登录项与扩展」中检查对应的后台项目。不同版本菜单名称可能不同。无需为本工具关闭系统安全功能或授予完全磁盘访问权限。[Apple 登录项与扩展说明](https://support.apple.com/zh-cn/guide/mac-help/mh15189/mac)
- **兼容性**：合盖模式依赖本机对 `pmset -a disablesleep` 的支持。锁屏使用私有接口，macOS 更新或设备管理策略可能影响这些功能。建议首次使用时先做下方短测。

> 合盖模式不限时，电量低于 20% 也不会自动停止。长任务建议接电，保持通风。装包前关闭合盖模式。耗尽电池、系统保护或重启仍可能中断任务。

### MacBook 系统设置清单

从左上角 ** → 系统设置** 进入。**屏幕熄灭后，Mac 仍可继续运行任务。** 使用 AwakeDots 可以保留原来的熄屏时间，下面的 2 分钟和 5 分钟只是省电建议。

| 设置位置 | 建议怎么选 |
| --- | --- |
| 电池 → 选项 → 使用电源适配器供电且显示器关闭时，防止自动进入睡眠 | **可保持原设置**。如果希望退出应用后，插电熄屏时 Mac 仍不因闲置而休眠，可以打开。此项仅在接电时生效，无法单独阻止合盖休眠。 |
| 电池 → 低电量模式或能耗模式 | **按个人习惯保留**，无需切换到高能耗模式。 |
| 显示器 | **无需调整**亮度、分辨率或刷新率。新版 macOS 的自动熄屏时间在下方的「锁屏」里设置。 |
| 锁屏 → 使用电池供电且不活跃时关闭显示器 | 可选 **2 分钟**，减少电池消耗。 |
| 锁屏 → 使用电源适配器供电且不活跃时关闭显示器 | 可选 **5 分钟**，无需设为「永不」。 |
| 锁屏 → 屏幕保护程序启动或显示器关闭后需要密码 | 建议选 **立即**。离开电脑前仍建议主动锁屏。 |

要合盖运行，请安装助手并确认中间的笔记本图标已变绿。不同机型和系统版本的选项可能略有差异。可查阅 Apple 的[电池设置](https://support.apple.com/zh-cn/guide/mac-help/mchlfc3b7879/mac)和[锁屏设置](https://support.apple.com/zh-cn/guide/mac-help/mh11784/mac)。

## 安装

从 GitHub 下载源码并解压。需要 Xcode Command Line Tools，缺少时先运行 `xcode-select --install` 并等待安装完成。在源码目录打开终端，用日常使用的账户运行以下命令，无需 sudo。

```sh
bash build.sh
open build/AwakeDots.app
```

只需要普通防休眠和锁屏时，到这里即可。要使用合盖模式，请先检查 [助手源码](Guard.m) 和 [安装脚本](install.in)，然后运行以下命令，在 macOS 验证窗口授权。

```sh
bash build/install.command
```

助手作为系统级 LaunchDaemon 运行，会修改全机休眠设置。它校验本机构建账户及应用签名。**重新构建或升级前先关掉合盖模式并退出应用**，再构建并重装匹配的助手。日常点击按钮无需反复输入密码。

## 按钮联动

- **左侧太阳**：开启时运行 `caffeinate -i`，阻止闲置休眠。关闭时同时关闭合盖模式。
- **中间笔记本**：开启时自动点亮太阳。再点一次，太阳恢复为开启合盖模式之前的状态。
- **右侧锁**：保留当前模式并锁屏。若两个开关原本都关着，会开启普通防休眠，解锁后继续生效。它不会独自开启合盖模式。

## 第一次如何验证

确认中间的笔记本已变绿。在终端运行以下命令，合盖约 30 秒，再开盖按 Control + C 停止。

```sh
while true; do date; sleep 5; done
```

若合盖期间仍每隔约 5 秒出现时间记录，说明本机任务在继续执行。若有长时间空档，运行以下只读命令检查最近的休眠事件和助手状态。

```sh
pmset -g log | grep 'Entering Sleep state' | tail -5
launchctl print system/local.awakedots.StayAwake.guard
```

- 若看到与测试时间对应的 `Clamshell Sleep`，请确认中间按钮已开启。若仍无法维持唤醒，不要依赖本机合盖运行重要任务。
- 若助手不存在或提示版本不匹配，检查后台权限并重新运行安装脚本。不要同时使用多个修改全机休眠设置的工具。
- 防休眠不能保证联网、远程会话或第三方应用自身的后台行为。

## 关闭与卸载

关闭合盖模式并退出应用。安装过助手的用户运行 `bash build/uninstall.command`，然后再移除构建目录。正常退出或应用连接断开时，助手会尝试恢复系统休眠设置。

异常退出后若无法休眠，可运行 `ioreg -r -c IOPMrootDomain -d 1 | grep SleepDisabled` 检查。仅在显示 Yes 且确认是本工具遗留设置时，运行 `sudo pmset -a disablesleep 0` 恢复。

应用不联网，不采集使用数据。构建产物绑定本机账户和应用签名，分发时请只分享源码。
