# Repo Safe Directory Tool

一个 Windows 小工具，用来解决 Git 在新系统里提示 `detected dubious ownership` 的问题。

它不会修改仓库内容，也不会改变文件夹所有权；它只会为当前 Windows 用户执行等价于下面的 Git 配置：

```powershell
git config --global --add safe.directory "D:/repos/other/app-register"
```

## 使用方式

1. 双击 `RunRepoSafeDirectoryTool.cmd`。
2. 把仓库文件夹拖到窗口里，或者点击 `Browse...` 选择仓库文件夹。
3. 点击 `Trust this repo`。
4. 重新打开之前报错的软件或重新执行 Git 操作。

也可以直接把仓库文件夹拖到 `RunRepoSafeDirectoryTool.cmd` 上，窗口会自动填入这个路径。

## 适用场景

- 换了 Windows 系统后，同一个硬盘里的旧仓库被 Git 拒绝访问。
- 双系统或多系统共用一个仓库目录。
- 不想用 `takeown` / `icacls` 改文件所有权，避免影响旧系统访问。

## 说明

- 这个工具只影响当前系统、当前 Windows 用户的 Git 全局配置。
- 老系统不会被这个工具改动。
- 如果 Git 不在 PATH 里，工具会自动尝试常见安装位置，例如 `C:\Program Files\Git\cmd\git.exe`。

## 自测

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\RepoSafeDirectoryTool.ps1 -SelfTest
```
