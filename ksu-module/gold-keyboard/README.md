# Gold Keyboard Remaps（本设备定制）

[Xiaomi Pad 9 Pro Max](https://www.mi.com/) 的物理键盘有两个 evdev 节点：

| 节点 | VID:PID | 名称 | 内容 |
|---|---|---|---|
| `event9` | `15d9:00a3` | Xiaomi Keyboard | 字母、F1–F12、SYSRQ |
| `event12` | `15d9:00a4` | Xiaomi Consumer | 亮度、音量、媒体键 |

Gold Keyboard Remaps（上游 [`Goldzxcbug/Gold_Keyboardremaps`](https://github.com/Goldzxcbug/Gold_Keyboardremaps)）
通过 `EVIOCGRAB` 拦截物理键盘、用 `/dev/uinput` 造一个虚拟设备转发（可改写）按键，
从而给键盘加上 Fn 组合键、启动器等能力。

## 为什么要本目录

上游把虚拟设备的 VID:PID 设成 `0xffff:0xffff`，刻意避开真实硬件。但 **MIUI 只为
原生键盘 `15d9:00a3` 启用系统级快捷键**——截图、音量、亮度、勿扰、小爱、锁屏。
ID 不匹配时 MIUI 直接跳过该设备，这些键全部失效。

因此需要一个常量级别的改写。本目录把它保存为 patch，构建时应用，不保存上游源码
副本（避免和上游分叉后长期失同步）。

```
patches/0001-xiaomi-15d9-00a3-identity.patch      虚拟设备身份改写
patches/0002-android-system-key-output.patch      android_mapping 与独立 Xiaomi Keyboard SysKeys 节点
config/config.conf                                默认方案全透传 + Anland 方案（顶排→F1–F12、Fn 层系统键）
```

**Anland 侧必须同步**：Anland 判断"是否安装 Gold"时硬编码上游身份
`0xffff:0xffff`（Java `GoldKeyboard.java` 与 native `input_grab.c`）。本设备
定制后虚拟身份是 `15d9:00a3`，因此 Anland 需要按
`collegeming/anland` 的 `gold-identity-15d9` 分支（同时接受两种身份）重新
编译安装，否则设置里的 Gold 输入源不可选。

## 构建

由 `.github/workflows/build-gold-keyboard-ksu.yml` 完成，不需要本地 NDK：

- checkout 上游固定 tag（`v1.1.3`，commit 做精确校验）
- 应用 `patches/*.patch`（应用前 `--check`，应用后校验身份常量与 Android 输出节点）
- 调用上游自带的 `.github/workflows/manual-build.yml` 同款步骤：NDK clang 编
  `fn_remap.c`、javac+d8 编 `ColorOS.java`、打包模块 zip
- 上传 artifact（可选发布 Release）

本地手动构建也支持（需要 NDK r27c 或更新）：

```sh
GOLD_SRC=/path/to/Gold_Keyboardremaps \
  ksu-module/gold-keyboard/build-module.sh --ndk /path/to/android-ndk-r27c
```

## 安装

1. KernelSU Manager → 模块 → 从本地安装 → 选 zip
2. 重启
3. 验证身份（应显示 `15d9:00a3`）：
   ```sh
   adb shell getevent -pl | grep -A4 'Gold Keyboardremaps'
   ```

## 与 Anland 的配合

Anland 沉浸式模式要抓取按键转发给容器桌面。默认输入源 `direct_event_nodes` 会
直接 grab 物理 `event9`，与 Gold 争用同一节点（`EVIOCGRAB` 返回 `EBUSY`），
两者不能共存。

必须把 Anland 输入源切到 **`direct_plus_gold_keyboard`**：触摸/指针/手柄直连，
键盘经 Gold 的虚拟设备。切换后：

- Anland 进入沉浸式 → 写 `/data/adb/modules/Gold_Keyboardremaps/anland-profile`
  → Gold 每秒轮询到该文件 → 切到 Anland 配置
- 退出沉浸式 → 删除该文件 → Gold 回到默认直通，Android 原生快捷键恢复

## 两条输出通道（0002）

Anland 沉浸式会 grab 所有名字以 `Gold Keyboardremaps` 开头的虚拟节点；如果 Fn 层系统键也走这个节点，Android 将收不到亮度/音量等按键。因此配置区分：

- `mapping=`：写入 Gold 虚拟键盘，进入 Anland 容器桌面；用于顶排 `KEY_BRIGHTNESSDOWN=>KEY_F1` 等，桌面的 `F1` 由 niri/Umbriel 绑定到 `/usr/bin/mark-shot`，`F3` 绑定到 `mark-shot --pin-clipboard`。
- `android_mapping=`：写入独立节点 `Xiaomi Keyboard SysKeys`（`15d9:00a3`，版本 `0x0102`，不声明字母键、不带 Gold 名称前缀）；Anland 不会 grab 它，MIUI 仍按原生键盘处理。`KEY_F1=>KEY_BRIGHTNESSDOWN` 等 Fn 层系统键必须放在这里。

WebUI 会保留已有的 `android_mapping=` 规则并以 `androidOutput` 标记写回；新加规则仍默认走 `mapping=`。

## 已验证按键（伪装 `15d9:00a3` 后）

| 功能 | evdev key | 结果 |
|---|---:|---|
| 截图 | `99` SYSRQ | MIUI 原生截图 + 动画 |
| 音量 ± | `115` / `114` | 生效 |
| 亮度 ± | `225` / `224` | 生效 |
| 静音 | `113` | 生效 |
| 麦克风静音 | `190` F20 | 生效 |
| 勿扰 / 小爱 / 锁屏 | `191`–`194` | 生效 |

注意：`120` 是 `KEY_RECENTAPPS`（不是 SYSRQ），会打开最近任务。
`0xffff:0xffff` + `99` 完全无反应，是这套 patch 存在的直接证据。

## 依赖与风险

- 需要 `/dev/uinput`。KernelSU 模块在 `post-fs-data` 阶段准备节点，`service.sh`
  启动守护进程。若设备策略禁止模块创建该节点，需单独评估 sepolicy。
- 模块会 grab 物理键盘；守护进程异常退出时输入会中断，`service.sh` 带重试。
- 与其它 grab 键盘的模块（如旧版 Anland 输入直连）冲突，见上文切换说明。
