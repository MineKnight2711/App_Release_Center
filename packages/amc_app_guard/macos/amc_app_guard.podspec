Pod::Spec.new do |s|
  s.name = 'amc_app_guard'
  s.version = '0.0.1'
  s.summary = 'AMC App Guard native watcher.'
  s.description = 'Freezes locked apps until their password is entered.'
  s.homepage = 'https://example.invalid/amc-local-plugin'
  s.license = { :type => 'Proprietary' }
  s.author = 'AMC'
  s.source = { :path => '.' }
  s.source_files = 'amc_app_guard/Sources/amc_app_guard/**/*.swift'
  s.dependency 'FlutterMacOS'
  s.osx.deployment_target = '12.0'
  s.swift_version = '5.0'
end
