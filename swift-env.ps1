# Swift on Windows 编译环境（免管理员，本地依赖）
$root = "C:\Users\47497879\WorkBuddy\2026-12-13-10-39-40"
$tc = "C:\Users\47497879\AppData\Local\Programs\Swift\Toolchains\6.4.3+Asserts\usr\bin"
$sdk = "C:\Users\47497879\AppData\Local\Programs\Swift\Platforms\6.4.3\Windows.platform\Developer\SDKs\Windows.sdk"
$msvcInc = "$root\msvc-tools\unpack\VC\Tools\MSVC\14.52.37025\include"
$sdkInc = "$root\msvc-sdk\c\Include\10.0.22621.0"

$env:SDKROOT = $sdk
$env:INCLUDE = "$msvcInc;$sdkInc\ucrt;$sdkInc\um;$sdkInc\shared;$sdkInc\winrt;$sdk\usr\include"
$env:LIB = "$root\msvc-sdk\c\um\x64;$root\msvc-sdk\c\ucrt\x64;$root\msvc-tools\unpack\VC\Tools\MSVC\14.52.37025\lib\x64"
$env:PATH = "$tc;$env:PATH"
