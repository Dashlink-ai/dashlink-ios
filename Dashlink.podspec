Pod::Spec.new do |s|
  s.name             = 'Dashlink'
  s.version          = '1.0.0'
  s.summary          = 'Dashlink iOS SDK for App Dynamic Links and deferred first-open recovery.'
  s.homepage         = 'https://github.com/dashlink/dashlink-ios'
  s.license          = { :type => 'Apache-2.0', :file => 'LICENSE' }
  s.author           = { 'Dashlink' => 'hello@dashlink.ai' }
  s.source           = { :git => 'https://github.com/dashlink/dashlink-ios.git', :tag => s.version.to_s }
  s.ios.deployment_target = '13.0'
  s.swift_version    = '5.9'
  s.source_files     = 'Sources/Dashlink/**/*.swift'
  s.frameworks       = 'Foundation', 'UIKit'
end
