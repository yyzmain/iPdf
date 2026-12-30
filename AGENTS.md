# iPdf 项目规则

每次修改完成后，执行 `bash scripts/install-app.sh --quit`，重新构建并安装到 `/Applications/main/iPdf.app`。确认签名和可执行文件一致性校验通过后再报告安装成功。

每批修改都需要新版本号。构建时由 scripts/version.sh 对比本机已安装版本及项目内容，自动递增补丁号和构建号。发布新主版本或次版本时在 Resources/Info.plist 同时指定更高的构建号。安装后核对并报告版本号。
