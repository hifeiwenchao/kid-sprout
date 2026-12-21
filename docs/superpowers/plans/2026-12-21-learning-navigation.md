# Learning Navigation Implementation Plan

> **For agentic workers:** Use superpowers:executing-plans to implement this plan task by task.

**Goal:** 手机底部精简到学习、画板、游戏，数字 0 放在最后教学。

**Architecture:** 原生端从当前页面推导所选标签。数字目录、推荐和儿歌共用课程表派生的教学顺序。

**Tech Stack:** SwiftUI、Jetpack Compose、XCTest、JUnit、ADB。

**Spec:** [手机三栏导航与数字教学顺序](../specs/2026-12-21-learning-navigation-design.md)

## Global Constraints

- 以数字值标识课程，兼容本地 v1 进度及离线资源。保留游戏规则、画板和宽屏侧栏。
- 保留三科直达、成就、家长入口，以及课程完成与游戏结算后的引导。

## Review Focus

- 老记录已学 0 或乱序学习时，按 1 至 10 再到 0 补齐空缺。
- 10 和 0 双向翻页正确，儿歌句序、数字和点读内容一致。
- 学科之间切换及游戏转课后，底部「学习」高亮，关闭课程可继续浏览本学科。
- 窄屏和大字体下三科可操作，手机横屏可访问全部底部入口。
- 宽屏保留三科独立入口，Android 返回键逐层退出弹窗和目录。

### Task 1: 数字教学顺序

**接口**　Swift 与 Kotlin 的 `Curriculum.numbersInTeachingOrder` 提供按教学顺序排列的数字课列表。

- [x] 在 `native/ios/Tests/KidSproutCoreTests/ActivityTests.swift` 和 Android `ParityTest.kt` 更新新用户和复习预期，逐课验证 `1...10 + [0]` 及旧进度。在 `AppUITests.swift` 检查首尾和儿歌。用原实现确认测试能捕获 0 排在首位。
- [x] 在 `Models.swift`、`ContentModels.kt` 统一推荐和目录顺序。在 `CourseViews.swift`、`CoursePages.kt`、`NumberRhyme.kt` 按教学位置翻页和播放，按数字取对应内容。
- [x] 用 `swift test --package-path native/ios`、Android `./gradlew testDebugUnitTest` 及模拟器验证，通过后提交数字调整。

### Task 2: 三栏导航与选科

**接口**　`Area` 和 `Page` 从当前学科推导学习标签，首页使用任务一的学习目标。

- [ ] 在 `AppUITests.swift` 和 `native/android/scripts/learning-flow-smoke.mjs` 验证三个标签的顺序、选科、跨科、返回、转课和宽屏入口。先在六项导航上验证差异。
- [ ] 更新 `KidSproutApp.swift` 以及 Android 的 `AppState.kt`、`MainActivity.kt` 和 `HomePage.kt`。实现同屏三科、顶部切科、返回学习首页和底栏选中状态，更新客户端说明。
- [ ] 验证 iPhone、iPad、Android 小屏和宽屏、游戏转课、画板以及大字体，执行原生测试、Release 构建、`npm test` 与资源校验。提交后核对远端并推送。
