# ZTE G7615 + G7615V2 ImageBuilder 打包（pon + nikki-concord）

不是源码全编出固件：先 `build-imagebuilder` 一次全编产 standalone ImageBuilder
（ZWRT@next，zte/zx279133 双 profile，含 PON 包与 nikki 依赖、BTF 内核），
之后 `package-image` 下载 IB + user-7392/nikki-concord 预编译 apk
（luci-app-nikki-concord，aarch64_cortex-a53，Concord 核心+LuCI 单包）
注入 IB `packages/`，双 profile 组装，几分钟出固件。

- PON：ZTE_ONU_COMMON_PACKAGES 已含 kmod-zte-npu-pon、zte-pon-tools、
  luci-app-zte-pon+中文；G7615V2 另有 zte-fttrd/luci-app-zte-fttr（打包时加）。
- 两台不能混刷：G7615 (ZX279132 Syzygy 双 UBI) / G7615V2 (ZX279133 动态 UBI)。
- flow offload 首启默认关（NPU 卸载可能绕过 nikki TPROXY/TUN 分流）。
- nikki-concord 为实验项目（上游声明非长期维护），默认禁用先配订阅再启用。
