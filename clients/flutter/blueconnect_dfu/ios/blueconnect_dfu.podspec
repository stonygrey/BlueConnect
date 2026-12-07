# Copyright © 2026 Stony Grey LLC.
# SPDX-License-Identifier: MIT
Pod::Spec.new do |s|
  s.name             = 'blueconnect_dfu'
  s.version          = '2.0.0'
  s.summary          = 'Firmware update for BlueConnect devices through Nordic\'s MCUmgr library.'
  s.description      = <<-DESC
Runs Nordic's MCUmgr firmware update sequence. Each MCUmgr frame is passed to
Dart, which sends it on a Noise session.
                       DESC
  s.homepage         = 'https://github.com/stonygrey/BlueConnect'
  s.license          = { :type => 'MIT' }
  s.author           = { 'Stony Grey LLC' => 'hello@stonygrey.com' }
  s.source           = { :path => '.' }
  s.source_files = 'blueconnect_dfu/Sources/blueconnect_dfu/**/*.swift'
  s.dependency 'Flutter'
  # Nordic's MCUmgr client. Its frames go through DartTransport, not its own
  # Bluetooth transport.
  s.dependency 'iOSMcuManagerLibrary', '1.15.1'
  s.platform = :ios, '18.0'

  # Flutter.framework does not contain a i386 slice.
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES', 'EXCLUDED_ARCHS[sdk=iphonesimulator*]' => 'i386' }
  s.swift_version = '5.9'
end
