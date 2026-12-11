# pure-writer-linux-agent

本项目是一个让 Windows 版本的纯纯写作 2 能够在 Linux 环境下运行的兼容层。当前已测试可用版本：v5.7.0 ~ v7.0.0，其余版本未经测试，请谨慎使用。

![关于页面截图](./.github/images/sample.png)

## 功能

- 自动解包 Windows 版安装包并安装
- 修复 Linux 端无法显示字体
- 修复 Linux 端字体菜单硬编码白名单
- 修复云同步登录时非 GNOME 桌面拉起浏览器失败
- 补全 Linux 原生 `lib7-Zip-JBinding` 支持

> [!CAUTION]
> - Pure Writer 2 附带的 `puremarkdown`、`purewebp` 仅包含 Windows/macOS 原生库，Markdown 与图片插入等涉及这些特定原生组件的功能可能会受限或回退。
> - 若上游大幅重构相关逻辑，兼容层可能会失效。

## 一键安装

准备纯纯写作 2 官方原版 Windows 安装包和 Java 17 及以上版本运行环境，即可开始食用。

```bash
bash <(curl -sSL https://raw.githubusercontent.com/crrashh1542/pure-writer-linux-agent/main/install.sh)
```

## 分步开始

### 1. 安装到 /opt/PureWriter2

clone 本项目，运行 `install.sh` 即可开始安装。你可以直接在参数中传入路径，或交互式提示输入。参数详情请见 [`install.sh`](./install.sh)，举个栗子：

使用本地手动构建，并额外导入自定义字体
```bash
sudo ./install.sh /path/to/PureWriter-x.y.z-Windows-x64.exe --build \
  --extra-fonts /path/to/LXGWWenKai-Regular.ttf
```

指定安装到个人目录

```bash
./install.sh /path/to/PureWriter-x.y.z-Windows-x64.exe \
  --prefix "$HOME/.local/share/pure-writer-2"
```

### 2. 手动编译构建兼容层

```bash
./build.sh
```

产物输出至 build/pure-writer-linux-agent.jar。编译后若要执行安装，在启动命令中加上 `-javaagent:/path/to/pure-writer-linux-agent.jar` 即可。

### 3. 卸载

```bash
sudo ./uninstall.sh
```

若安装到了自定义目录，请加上 `--prefix <dir>`。卸载脚本会移除程序、快捷方式、图标与项目创建的字体软链接，但会保留你的写作数据与配置（`~/PureWriter` 与 `~/.java/.userPrefs`）。

## 其它
Pure Writer（纯纯写作）及其商标、二进制程序版权归原作者所有。随安装包附带或用户自行导入的字体均受各自原始授权协议约束，使用者需自行确保拥有合法的本地副本与使用许可。

(C) 2026 crrashh1542. Licensed under [GPL-3.0](./LICENSE).