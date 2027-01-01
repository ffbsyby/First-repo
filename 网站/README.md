# 个人主页

纯静态个人网站，适用于 GitHub Pages 部署，无需构建工具。

## 结构

- `index.html`：主页
- `css/style.css`：样式
- `js/main.js`：交互（含上传演示与大小限制）
- `assets/`：可下载的静态文件

## 部署到 GitHub Pages

1. 将本目录内容推送到 GitHub 仓库（建议仓库名 `<username>.github.io` 或任意仓库开启 Pages）。
2. 在仓库 Settings → Pages 中选择分支（如 `main`）与根目录 `/`。
3. 保存后等待部署完成，访问生成的 URL。

## 上传说明

本站为纯静态、无后端，「文件上传」区域仅做前端演示：选择/拖拽文件后仅在浏览器内展示并校验大小（单文件不超过 5 MB），不会保存或传输文件。
