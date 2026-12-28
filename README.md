# ikun跳舞

微信桌宠插件，by Wlop。版本 1.0.6。

> 本插件以及源码全部开源免费使用，如果付费就是被骗了。

## 功能

- 绿幕抠像 85 帧透明底动画，循环播放跳舞
- 全屏拖动，可贴任意边缘，位置记忆
- 二指捏合缩放（0.6x–2.5x），大小记忆
- 双击变小 / 恢复（不透明）
- 长按隐藏 10 秒后自动回来
- 开关入口：装了 wcplugins 时注册进「插件」列表显示「ikun跳舞 1.0.6」；没装 wcplugins 时自动兜底注入微信「设置」页一行「ikun跳舞 1.0.6」。点击进入二级页开关，默认关闭，拨动实时显隐

## 安装

### 方式一：巨魔注入 dylib

1. 需要巨魔 TrollStore + TrollFools 注入工具。
2. 用 TrollFools 把编译好的 `ikunDance.dylib` 注入微信。
3. 杀掉微信重新打开。
4. 开关在「我 → 插件 → ikun跳舞」二级页里（需 wcplugins）；没装 wcplugins 时开关入口自动出现在微信「我 → 设置」页的「ikun跳舞」一行，点击进入二级页。三击桌宠也可开关。

### 方式二：越狱打包 deb

越狱环境也可打包成 deb 使用，按环境选对应架构：

- rootless 越狱：`iphoneos-arm64` 版 deb
- roothide 越狱：`iphoneos-arm64e` 版 deb（如 `com.wlop.ikundance_1.0.6_iphoneos-arm64e.deb`）

1. 把 deb 传到手机，用 Sileo / Zebra / Filza 打开安装。
2. 杀掉微信重新打开。
3. 开关同样在插件列表二级页里（需 wcplugins）；没装 wcplugins 时自动兜底到微信「设置」页「ikun跳舞」一行。三击桌宠也可开关。

### 卸载

- 巨魔版：在 TrollFools 里移除注入即可。
- 越狱 deb 版：在 Sileo / Zebra 里卸载 `com.wlop.ikundance`，杀掉微信重新打开。

适用：iOS 16.1 已验证（arm64 + arm64e 双架构）。

## 编译

源码：`Tweak.m` + `frames.h`（85 帧透明 PNG 内嵌为 C 数组，单个 dylib 无外部依赖）。

用 Theos 工具链或 clang 交叉编译，链接 UIKit / Foundation / CoreGraphics，ldid 签名：

```bash
export THEOS=~/theos
SDK=$THEOS/sdks/iPhoneOS16.5.sdk
TC=$THEOS/toolchain/linux/iphone/bin
for arch in arm64 arm64e; do
  $TC/clang -target $arch-apple-ios15.0 -isysroot $SDK \
    -fobjc-arc -shared -framework UIKit -framework Foundation \
    -framework CoreGraphics -o ikunDance-$arch.dylib Tweak.m
done
$TC/lipo -create ikunDance-arm64.dylib ikunDance-arm64e.dylib -output ikunDance.dylib
$TC/ldid -S ikunDance.dylib
```

帧图生成：绿幕视频抽帧（12fps）→ chroma key 抠像 + 去绿边 → 透明 PNG → 转 C 数组写入 `frames.h`。

## 说明

- 桌宠窗口独立悬浮，不 hook 微信页面布局；启动/面容验证阶段不创建窗口，避免白屏卡死。
- 使用第三方插件有封号风险，后果自负。

## License

MIT
