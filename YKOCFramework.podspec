
Pod::Spec.new do |spec|
  spec.name         = "YKOCFramework"
  spec.version      = "1.4.1"
  spec.summary      = "Server-encrypted config and an encrypted local analytics sink, without network or encryption APIs."
  spec.description  = <<-DESC
YKOCFramework reads a server-encrypted online_config.yk with the device RSA key,
publishes plaintext app_config.json, and exposes logging and configuration access
through one public facade. It makes no network requests and exposes no encryption API.
It also buffers analytics events in memory and appends them as AES-256-GCM-encrypted
batches (keys wrapped with the host RSA-2048 public key) to a local dig file for the
host to upload.
                       DESC

  spec.homepage     = "https://github.com/yykedward/YKOCFramework"
  spec.license      = { :type => "MIT", :file => "LICENSE" }
  spec.author       = { "edward" => "534272374@qq.com" }
  spec.source       = { :git => "https://github.com/yykedward/YKOCFramework.git", :tag => spec.version.to_s }
  spec.ios.deployment_target = "15.0"
  spec.swift_version = "5.0"
  spec.framework = 'UIKit', 'Foundation', 'CoreFoundation', 'Security'
  spec.vendored_frameworks = "XCFramework/YKOCFramework.xcframework"
  spec.resource_bundles = { 'YKOCFramework' => ['YKOCFramework/PrivacyInfo.xcprivacy'] }
end
