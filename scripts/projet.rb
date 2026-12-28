# Régénère Zapline.xcodeproj. À relancer seulement si on ajoute un fichier dans App/ ou un réglage :
#   gem install xcodeproj && ruby scripts/projet.rb
# Le code de l'app est dans le paquet Swift (Sources/), que Xcode relit tout seul.
require 'xcodeproj'

Dir.chdir(File.expand_path('..', __dir__))
project = Xcodeproj::Project.new('Zapline.xcodeproj')
target = project.new_target(:application, 'Zapline', :ios, '16.0')
group = project.new_group('App', 'App')
target.add_file_references([group.new_file('ZaplineApp.swift')])
target.add_resources([group.new_file('Assets.xcassets'), group.new_file('PrivacyInfo.xcprivacy')])
group.new_file('Info.plist')
group.new_file('Mac.entitlements')

# new_target relie Foundation.framework avec un chemin propre à iOS : inutile, et faux pour le Mac.
target.frameworks_build_phase.clear

package = project.new(Xcodeproj::Project::Object::XCLocalSwiftPackageReference)
package.relative_path = '.'
project.root_object.package_references << package
product = project.new(Xcodeproj::Project::Object::XCSwiftPackageProductDependency)
product.product_name = 'ZapUI'
target.package_product_dependencies << product
link = project.new(Xcodeproj::Project::Object::PBXBuildFile)
link.product_ref = product
target.frameworks_build_phase.files << link

target.build_configurations.each do |configuration|
  configuration.build_settings.merge!(
    'PRODUCT_NAME' => 'Zapelio',
    'PRODUCT_BUNDLE_IDENTIFIER' => 'fr.zapline.app',
    'SDKROOT' => 'auto',
    'SUPPORTED_PLATFORMS' => 'iphoneos iphonesimulator macosx',
    'SUPPORTS_MACCATALYST' => 'NO',
    'TARGETED_DEVICE_FAMILY' => '1,2',
    'IPHONEOS_DEPLOYMENT_TARGET' => '16.0',
    'MACOSX_DEPLOYMENT_TARGET' => '13.0',
    'SWIFT_VERSION' => '5.0',
    'MARKETING_VERSION' => '0.5.0',
    'CURRENT_PROJECT_VERSION' => '1',
    'GENERATE_INFOPLIST_FILE' => 'NO',
    'INFOPLIST_FILE' => 'App/Info.plist',
    'ASSETCATALOG_COMPILER_APPICON_NAME' => 'AppIcon',
    'CODE_SIGN_STYLE' => 'Automatic',
    'CODE_SIGN_ENTITLEMENTS[sdk=macosx*]' => 'App/Mac.entitlements',
    'LD_RUNPATH_SEARCH_PATHS' => ['$(inherited)', '@executable_path/Frameworks'],
    'LD_RUNPATH_SEARCH_PATHS[sdk=macosx*]' => ['$(inherited)', '@executable_path/../Frameworks']
  )
end

# Gestes essayés sur le simulateur (Tests/ZaplineUITests). N'entre pas dans l'app.
essais = project.new_target(:ui_test_bundle, 'ZaplineUITests', :ios, '16.0')
dossier = project.new_group('ZaplineUITests', 'Tests/ZaplineUITests')
essais.add_file_references(%w[GestesTests.swift PremiumTests.swift].map { |nom| dossier.new_file(nom) })
# Boutique simulée d'Apple : elle reste dans les essais.
essais.add_resources([dossier.new_file('Zapelio.storekit')])
essais.frameworks_build_phase.clear
essais.add_dependency(target)
essais.build_configurations.each do |configuration|
  configuration.build_settings.merge!(
    'PRODUCT_BUNDLE_IDENTIFIER' => 'fr.zapline.app.essais',
    'TEST_TARGET_NAME' => 'Zapline',
    'GENERATE_INFOPLIST_FILE' => 'YES',
    'TARGETED_DEVICE_FAMILY' => '1,2',
    'SWIFT_VERSION' => '5.0',
    'CODE_SIGN_STYLE' => 'Automatic'
  )
end

project.save
scheme = Xcodeproj::XCScheme.new
scheme.add_build_target(target)
scheme.set_launch_target(target)
scheme.add_test_target(essais)
scheme.save_as(project.path, 'Zapline', true)
