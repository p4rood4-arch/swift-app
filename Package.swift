// swift-tools-version: 5.9
import PackageDescription
import AppleProductTypes

let package = Package(
    name: "CivilBoard",
    platforms: [
        .iOS("17.0")
    ],
    products: [
        .library(
            name: "AppModule",
            targets: ["AppModule"]
        ),
        .iOSApplication(
            name: "CivilBoard",
            targets: ["AppModule"],
            bundleIdentifier: "com.p4rood4.civilboard",
            displayVersion: "1.0",
            bundleVersion: "1",
            supportedDeviceFamilies: [
                .pad,
                .phone
            ],
            supportedInterfaceOrientations: [
                .portrait,
                .landscapeRight,
                .landscapeLeft,
                .portraitUpsideDown(.when(deviceFamilies: [.pad]))
            ],
            capabilities: [
                .camera(purposeString: "يستخدم التطبيق الكاميرا لتصوير المستندات وإدراج الصور في الملاحظات."),
                .microphone(purposeString: "يستخدم التطبيق الميكروفون لتسجيل الصوت والإملاء داخل الملاحظات."),
                .speechRecognition(purposeString: "يستخدم التطبيق التعرف على الكلام لتحويل الإملاء الصوتي إلى نص.")
            ]
        )
    ],
    targets: [
        .executableTarget(
            name: "AppModule",
            path: "Sources/AppModule"
        )
    ]
)
