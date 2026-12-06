<div align="center">
  <h3 align="center">AliyunpanSDK</h3>
  <p align="center">
    <a href="https://cocoapods.org/pods/AliyunpanSDK"><img src="https://img.shields.io/cocoapods/v/AliyunpanSDK?color=%23526efa"/></a>
    <a><img src="https://img.shields.io/badge/Platforms-macOS_iOS_tvOS_visionOS-Green"/></a>
  </p>

  <p align="center">
  This is the open-source SDK for Aliyunpan OpenAPI. 
  </p>
  <p align="center">
    <a href="https://github.com/alibaba/aliyunpan-ios-sdk/tree/main/Demo">示例</a>
    ·
    <a href="https://github.com/alibaba/aliyunpan-ios-sdk/issues/new?labels=bug">反馈 Bug</a>
    ·
    <a href="https://github.com/alibaba/aliyunpan-ios-sdk/issues/new?labels=feature">提交需求</a>
  </p>
</div>

## 准备工作

在开始前，请查看阿里云盘开放平台接入指南：

[👉 如何注册三方开发者](https://www.yuque.com/aliyundrive/zpfszx/tyzl591kxmft4e81)

## 快速开始

### 1. 创建 Client
```swift
let client: AliyunpanClient = AliyunpanClient(
    .init(
        appId: "YOUR_APP_ID",
        scope: "YOUR_SCOPE", // e.g. user:base,file:all:read
    )
)
```

### 2. 授权
你可以使用 SDK 提供的多种授权方式授权
#### [Credentials](https://alibaba.github.io/aliyunpan-ios-sdk/Enums/AliyunpanCredentials.html)

| 授权方式 | 描述 | **不需要** Server | **不需要**阿里云盘客户端 |
| :----: | :----: | :----: | :----: |
| pkce | pkce 授权 | ✅ | ✅ |
| sso | sso pkce 授权 | ✅ | ✅ |
| server | 业务后端授权 | ❌ | ✅ |
| qrCode | 二维码授权 | ✅ | ✅ |
| token | 注入 token 授权 | ✅ | ✅ | 

```swift
client.authorize(credentials: credentials)
```

### 3. 发送命令

使用 SDK，你可以轻松使用所有已提供的 OpenAPI 和它们的请求体、返回体模型

```swift
// Concurrency
try await client.send(
  AliyunpanScope.User.GetUsersInfo()) // -> GetUsersInfo.Response

try await client.send(
  AliyunpanScope.File.GetFileList(
    .init(drive_id: driveId, parent_file_id: "root")))) // -> GetFileList.Response
        
// Closure
client.send(
  AliyunpanScope.User.GetUsersInfo()) { result in
  /// do something
}
```

## 高级功能

### 上传
```swift
let uploader = client.uploader

// 上传
let task = Task {
  let file = try? await uploader.upload(
    fileURL: url,
    fileName: fileName,
    driveId: driveId,
    folderId: folderId,
    useProof: true // 是否开启快传
  )
}

// 取消
task.cancel()
```

### 下载
```swift
let downloader = client.downloader

// 下载
let task = downloader.download(file: file, to: destination)
// let task = downloader.tasks.first

// 修改并发数，默认为10
downloader.maxConcurrentOperationCount = 10

// 暂停
downloader.pause(task)
// 恢复
downloader.resume(task)
// 取消
downloader.cancel(task)

// AliyunpanDownloadDelegate
//   下载速度变化
//   func downloader(_ downloader: AliyunpanDownloader, didUpdatedNetworkSpeed networkSpeed: Int64)
//   下载任务状态变化 
//   func downloader(_ downloader: AliyunpanDownloader, didUpdateTaskState state: AliyunpanDownloadTask.State, for task: AliyunpanDownloadTask)
downloadr.addDelegate(DELEGATE)
```

#### 示例
[FileListViewController](Demo/Demo/Demo-iOS/FileListViewController.swift)

## 安装方式

#### Swift Package Manager

- File > Swift Packages > Add Package Dependency
- 添加 `https://github.com/alibaba/aliyunpan-ios-sdk.git`

#### CocoaPods

```ruby
target 'MyApp' do
  pod 'AliyunpanSDK', '~> 0.2'
end
```

## Pre-built binary (xcframework)

Pushing a `v*` tag or manually dispatching the `release-xcframework` workflow
publishes `AliyunpanSDK.xcframework.zip` on the release of that tag (dynamic,
`BUILD_LIBRARY_FOR_DISTRIBUTION=YES`, dSYMs included, three slices: ios-arm64 /
ios-arm64_x86_64-simulator / macos-arm64_x86_64). tvOS and visionOS are not
shipped. The release notes contain a ready-to-paste `binaryTarget(url:checksum:)`
snippet.

```swift
.binaryTarget(
    name: "AliyunpanSDK",
    url: "https://github.com/<owner>/aliyunpan-ios-sdk/releases/download/<tag>/AliyunpanSDK.xcframework.zip",
    checksum: "<sha256 from the release notes>"
)
```

The binary is built with Xcode 27, so consuming it requires a toolchain that
reads `::`-qualified module interfaces (Xcode 27 / Swift 6.4 or newer). The zip
is not byte-for-byte reproducible across runs, so always pin the checksum that
the release notes record for the published asset.

To build the same artifact locally:

```sh
scripts/build-xcframework.sh
# Output: artifacts/AliyunpanSDK.xcframework.zip + artifacts/checksums.txt
```

## 要求

- iOS 13.0+ (CocoaPods)
- Swift 5.0+ 

## 文档

[👉 文档](https://alibaba.github.io/aliyunpan-ios-sdk/)

## TODO
- Alamofire、URLSession 拓展

## License

This project is licensed under the [MIT License](LICENSE).
