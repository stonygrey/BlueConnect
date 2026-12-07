# Copyright © 2026 Stony Grey LLC.
# SPDX-License-Identifier: MIT
Pod::Spec.new do |s|
  s.name           = 'BlueConnectDfu'
  s.version        = '0.1.0'
  s.summary        = 'Firmware update for BlueConnect devices through Nordic\'s MCUmgr library.'
  s.description    = 'Runs Nordic\'s MCUmgr firmware update sequence. Each MCUmgr frame is passed to JavaScript, which sends it on a Noise session.'
  s.author         = { 'Stony Grey LLC' => 'hello@stonygrey.com' }
  s.homepage       = 'https://github.com/stonygrey/BlueConnect'
  s.license        = { :type => 'MIT' }
  s.platforms      = { :ios => '18.0' }
  s.source         = { :path => '.' }
  s.static_framework = true
  s.swift_version  = '5.9'

  s.dependency 'ExpoModulesCore'
  # Nordic's MCUmgr client. Its frames go through JsTransport, not its own
  # Bluetooth transport.
  s.dependency 'iOSMcuManagerLibrary', '1.15.1'

  s.pod_target_xcconfig = {
    'DEFINES_MODULE' => 'YES',
  }

  s.source_files = "**/*.{h,m,mm,swift,hpp,cpp}"
end
