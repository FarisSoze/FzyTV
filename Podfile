platform :tvos, '16.0'
install! 'cocoapods', :warn_for_unused_master_specs_repo => false

target 'IPTVPlayer' do
  # VLC engine: plays TS / HLS / MKV / MP4 with hardware decoding, and reports stream info
  pod 'TVVLCKit', '~> 3.5'
end

post_install do |installer|
  installer.pods_project.targets.each do |t|
    t.build_configurations.each do |c|
      c.build_settings['TVOS_DEPLOYMENT_TARGET'] = '16.0'
      c.build_settings['CODE_SIGNING_ALLOWED'] = 'NO'
    end
  end
end
