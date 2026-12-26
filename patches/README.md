# 补丁索引

| 目录 | 目标源码 | 固定基线 | 应用方式 |
| --- | --- | --- | --- |
| `anland/0001-consumer-stride-zero-fallback.patch` | `consumers/anland_v5/android_consumer/.../native_consumer.c` | `legacy` @ `436a264f0e5d` | `git apply` 到 Anland 仓库 |
| `anland/0002-consumer-gold-identity-15d9.patch` | `GoldKeyboard.java`、`input_grab.c` | 同上 | 同上 |
| `anland/0003-consumer-root-probe-local-fallback.patch` | `MainActivity.java` | 同上 | 同上 |
| `anland/0004-niri-pointer-axis-v120-zero.patch` | `producers/niri/anland_backend/input.rs` | 同上 | 同上 |
| `smithay/0001-afbc-linear-size-check.patch` | Anland 仓库内的 `producers/niri/Arch_v5/smithay.patch` 与 Debian13/Ubuntu2604 `sources.json` | 同上 | 同上 |
| `niri/0001-libdisplay-info-0.4.patch` | Anland 配方固定拉取的 niri v26.04 源码（`8ed0da44`） | niri PR #4916 方案，libdisplay-info-rs rev `a2890463` | 追加到 Anland `niri.patch` 之后，经 `NIRI_PATCH` 传入 `build.sh` |
| `mesa/mesa-dt-retire-patch.py` | `taowen/mesa` / `lfdevs/mesa-for-android-container` | `98f3d6229d61452cef80f8563af7c56ae599dc14` | 按脚本头部说明运行 |
| `mesa/mesa-kopper-lifecycle-patch.py` | 同上 | 同上 | kopper-retire 的前置补丁，先运行 |
| `mesa/mesa-kopper-retire-patch.py` | 同上 | 同上 | 按脚本头部说明运行 |
| `malibridge/malibridge-*.py` | `ASEbrahim/MaliBridge` | 各脚本头部记录的 commit | 按脚本头部说明运行 |
| `malibridge/afbc/0001-afbc-export-metadata.patch` | `ASEbrahim/MaliBridge` | `3cd7a2b` | `git am` 或 `git apply` |
| `malibridge/0001-control-socket.patch` | `ASEbrahim/MaliBridge` | `47ec18e` + mem-budget + AFBC | `git apply`，必须最后应用 |

## Anland / Smithay

旧 `0001-touch-seat.patch` 已退役：上游 PR #149 已在 `input.rs`/`mod.rs` 实现带幂等保护的 `queue_consumer_device_added()`，不能再叠加旧补丁。旧 `0002-pointer-axis-v120.patch` 已由刷新后的 `0004-niri-pointer-axis-v120-zero.patch` 取代。

候选补丁按顺序应用到 Anland 仓库：

```sh
git clone https://github.com/SuperTurtleDev/anland.git
git -C anland fetch --depth 1 origin 436a264f0e5d44ecf1ab4d206f859b404bdaa595
git -C anland checkout --detach FETCH_HEAD
for p in \
  patches/anland/0001-consumer-stride-zero-fallback.patch \
  patches/anland/0002-consumer-gold-identity-15d9.patch \
  patches/anland/0003-consumer-root-probe-local-fallback.patch \
  patches/anland/0004-niri-pointer-axis-v120-zero.patch \
  patches/smithay/0001-afbc-linear-size-check.patch; do
  git -C anland apply --check "$p" && git -C anland apply "$p"
done
```

`patches/smithay` 修改的是 Anland 的 `smithay.patch` 文件，不是 Smithay 源码。`producers/niri/Arch_v5/PKGBUILD` 在构建时把该文件应用到固定版本的 Smithay，因此 Smithay 源码本身不需要 fork。新配方只有 `Arch_v5/smithay.patch` 应用 AFBC；Debian13/Ubuntu2604 的 `sources.json` 同步登记调整后的 `smithay.patch` 哈希。

`git apply` 可能对 `smithay.patch` 的上下文行报 trailing whitespace；这是 unified diff 的单空格上下文标记，不是内容错误。

`build-niri-package` 的工作方式：对上游 Anland 应用上述补丁后，把未改动的 `Arch_v5/niri.patch` 与 `patches/niri/0001-libdisplay-info-0.4.patch` 拼成 `/build/niri.patch`，通过 `NIRI_PATCH` 交给 `build.sh`。该依赖补丁把三个 `libdisplay-info` crate 固定到支持 v0.4 的 fork，构建后检查 `niri-anland` 的 `NEEDED` 为 `libdisplay-info.so.4`、无 `.so.3` 和私有兼容 RUNPATH。

## Mesa

两个脚本分别生成 dt-retire 与 kopper-retire 的 Mesa 补丁。脚本会校验固定 commit，不匹配时拒绝执行。

`mesa-kopper-retire-patch.py` 校验的是打过生命周期诊断后的源码，因此必须先运行
`mesa-kopper-lifecycle-patch.py`；顺序相反时脚本会以源码哈希不匹配直接失败。

## MaliBridge

- `malibridge-mem-budget-patch.py`：服务端内存预算。
- `malibridge/0001-control-socket.patch`：预算 control socket（`control.sock`，`mbctl`/`mb-tray` 使用）；在 mem-budget 与 AFBC 之后应用。
- `malibridge-wsi-lifecycle-patch.py`：Wayland WSI 生命周期。
- `malibridge-wl-gone-patch.py`：wl_surface 销毁补偿，配合 `malibridge-wl-gone-shim.c`。
- `malibridge-format-capacity-patch.py`：dmabuf 格式容量 256 → 2048。
- `malibridge-hook2-patch.py`：去掉 teardown 时的无条件 `attach(NULL)+commit`。
- `afbc/0001-afbc-export-metadata.patch`：服务端按导出修饰符匹配导入，保留 AFBC 布局。

`malibridge-wl-gone-shim.c` 编译为 `libvkb_wl_gone.so`，由 Noctalia 包装器 `LD_PRELOAD`。
