Pod::Spec.new do |s|
  s.name             = 'Dashlink'
  s.version          = '1.0.2'
  s.summary          = 'Deep linking and deferred deep linking for Dashlink App Dynamic Links on iOS.'
  s.homepage         = 'https://docs.dashlink.ai/guides/app-dynamic-links/ios'
  s.documentation_url = 'https://docs.dashlink.ai/guides/app-dynamic-links/ios'
  s.license          = { :type => 'Apache-2.0', :file => 'LICENSE' }
  s.author           = { 'Dashlink' => 'hello@dashlink.ai' }
  s.source           = { :git => 'https://github.com/Dashlink-ai/dashlink-ios.git', :tag => s.version.to_s }
  s.ios.deployment_target = '13.0'
  s.swift_version    = '5.9'
  s.source_files     = 'Sources/Dashlink/**/*.swift'
  s.frameworks       = 'Foundation', 'UIKit'
end
