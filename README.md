# 萌呀启蒙

一款免费的亲子启蒙应用，支持网页、iPhone/iPad、Mac 和 Android 手机/平板，建议家长陪伴使用。无账号、广告或内购，学习记录保存在当前设备，不跨端同步。

## 主要功能

- **数字乐园**：认识 0–10，练习数数、数量对应和数字临摹。
- **拼音天地**：按 2024 新版人教版一年级上册 14 课顺序学习声母、韵母、整体认读音节和四声。
- **字母森林**：认识 A–Z 大小写、字母读音与基础单词。
- **游戏与画板**：三科各 20 个小游戏，配合记忆小剧场、课程临摹、自由绘画和图片保存。

拼音点读为合成语音的例字读音参考，不等同于标准拼音音素录音；音色与可用性取决于设备语音。课程与练习为自主制作的辅助内容，不使用教材原图。

## 网页开发

使用原生 JavaScript、CSS、SVG 和 Vite。

```sh
npm install
npm run dev
```

打开终端输出的网址。其他常用命令：

```sh
npm test         # 课程、题库、游戏与进度测试
npm run build    # 生产构建
npm run preview  # 预览构建
```

浏览器回归测试覆盖 Chromium 和 WebKit。

```sh
npx playwright install chromium webkit
npm run test:browser
```

网页三科在手动完成课程后记录进度，游戏奖励单独累计，兼容已有学习记录。数字课按点过的不同水果计数。

## 可选的启动统计与异常日志

家长区 → **帮助改进萌呀**，两项默认关闭，分别通过家长验证后开启。首次开启时生成本次安装独有的随机 UUID。各端统一使用 `app_id: kid-sprout`，向 `https://www.feiwenchao.com` 发送 JSON：

- `POST /api/telemetry/v1/report`：每次成功启动最多一个事件，失败重试复用原事件编号，退出后不补发。
- `POST /api/telemetry/v1/crash`：仅发送预设错误类别和必要的诊断字段。离线最多保留 20 条，7 天过期，每次启动最多补发 5 条。关闭开关会清除对应待发记录。

不上传学习记录、画作或原始异常文本。详见[隐私政策](public/privacy.html)。网页仅在生产构建的顶层页面上报，开发热更新不发送。`vite preview` 和 Docker 内的 Nginx 通过同源路径转发至 API；其他静态部署方式需配置同样的转发。自动化测试拦截请求，不写入生产统计。

## Docker 本地部署

安装并启动 Docker（含 Compose），在项目目录执行：

```sh
docker network create depends_proxy 2>/dev/null || true
docker compose up -d --build
```

访问 <http://localhost:8080>。可通过 `KID_SPROUT_PORT=3000 docker compose up -d --build` 更换端口；源码更新后重新执行构建命令。

```sh
docker compose logs -f  # 查看日志
docker compose down    # 停止服务
```

容器内的 [Nginx 配置](deploy/nginx/web.conf) 提供静态资源并转发上述两个接口。原站点 `kid.feiwenchao.com` 已下线，[原外部代理配置](deploy/nginx/kid-sprout.conf) 仅作参考。

## 原生客户端

Apple 端使用 SwiftUI，Android 端使用 Kotlin / Jetpack Compose，共用离线课程、题库与插画，不使用 WebView。支持 iOS 17+、macOS 14+ 和 Android 8+。

运行与打包方式见 [原生客户端文档](native/README.md)，验证范围见 [验证记录](native/VALIDATION.md)。

## 联系作者

一位 90 后程序员为自家孩子制作的启蒙应用。建议与问题反馈：<service@feiwenchao.com>。
