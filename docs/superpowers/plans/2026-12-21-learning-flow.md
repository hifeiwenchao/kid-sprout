# 学习流程优化实施计划

**目标**　保留数字、拼音、字母三个并列入口，让孩子从首页、课程完成处和游戏结束处都能直接进入下一项学习。

**架构**　SwiftUI 和 Compose 分别根据本机 v1 进度与实际课程表计算学习目标。按钮文案和打开的课程共用同一个目标，最近完成的学科单独保存在本机。

[学习流程优化设计](../specs/2026-12-21-learning-flow-design.md)

## Global Constraints

- 沿用六个学习空间、三科内容、v1 存档格式和原有游戏奖励规则。
- 复用原生导航和弹窗。跨学科或从游戏进入课程时，避免残留游戏、重复领奖和叠加弹窗。
- 相关验证通过后按仓库约定提交并推送当前分支，核对本地与远端提交。

## Review Focus

- 首次进入从数字 0 开始，旧记录能继续已开始的学科，推荐文案与实际课次一致。
- 乱序学习补齐未完成项，全学完时可以真正复习。三科入口能单独使用。
- 课程复习从顶部开始，切课同步数字、拼音音符和字母分组。完成、关闭、返回首页语义明确。
- 游戏结束优先游戏学科。复玩可用，关闭与转课不重复奖励，课内启动的游戏也能正确返回。

### Task 1: 原生学习目标

- [x] 在 Swift 的 `ActivityTests.swift` 和 Android 的 `ParityTest.kt` 中覆盖空进度、旧档、乱序、失效偏好、游戏学科、跨学科和全部完成。
- [x] 在 Swift 的 `Models.swift` 和 Kotlin 的 `ContentModels.kt` 中实现 `LearningPath`，为每一科提供具体课程和开始、继续或复习状态。首页和游戏分别按最近完成的学科与游戏所属学科选择目标。

### Task 2: 首页与课程

- [x] 在 Apple 的 `KidSproutApp.swift`、`CourseViews.swift` 与 Android 的 `AppState.kt`、`MainActivity.kt`、`HomePage.kt`、`CoursePages.kt` 中接入主按钮、三科直达和课内动作。
- [x] 验证首页直达、切课、再学一遍、回首页、重启恢复和完成三科后的复习。复习时保留最近完成的学科。

### Task 3: 游戏结束后继续学习

- [x] 在 Apple 的 `GameViews.swift`、`LessonTracingView.swift` 与 Android 的 `GamePlayer.kt`、`AppState.kt` 中复用课程入口。描画结束只给练习反馈。
- [x] 在 `AppUITests.swift` 和 `learning-flow-smoke.mjs` 中覆盖游戏通关和转课。检查课内游戏弹窗、游戏重玩、每局领奖次数和返回大厅。同步 Mac 测试中的练习面板操作。

### Task 4: 验收

- [x] 运行 `npm test`、`npm run native:content -- --check`、`npm run native:test:mac-drawing`、`swift test --package-path native/ios`。
- [x] 核对 360×640 Android 手机上的三科直达与游戏结束操作，检查 iPhone 横屏搜索、全屏画板保存和折叠工具箱。
- [x] 运行 iPhone 与 iPad 模拟器回归、Mac 测试目标编译，以及 iOS 和 macOS 的 Release 构建。
- [x] 在 `native/android` 中运行 `./gradlew testDebugUnitTest assembleDebug lintDebug assembleRelease`，使用专用手机模拟器验证学习与游戏路径。
