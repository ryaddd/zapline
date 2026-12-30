# La fiche de l'App Store : montre où elle en est chez Apple. Sans ENVOYER=true, ne change rien.
# Le journal est public : aucune coordonnée n'y est écrite, seulement « rempli » ou « vide ».
require_relative 'apple'
$jeton = jeton(ENV.fetch('ASC_KEY_P8'), ENV.fetch('ASC_KEY_ID'), ENV.fetch('ASC_ISSUER_ID'))

# Comme `appel`, mais une réponse d'erreur n'arrête pas la lecture.
def lire(chemin)
  uri = URI("https://api.appstoreconnect.apple.com#{chemin.start_with?('/') ? '' : '/v1/'}#{chemin}")
  reponse = Net::HTTP.start(uri.host, uri.port, use_ssl: true) { |h| h.get(uri.request_uri, 'Authorization' => "Bearer #{$jeton}") }
  json = JSON.parse(reponse.body.to_s.empty? ? '{}' : reponse.body)
  return json['data'] if reponse.is_a?(Net::HTTPSuccess)
  puts "  (#{chemin.split('?').first} : #{reponse.code} #{json['errors']&.map { |e| e['detail'] }&.join(' / ')})"
  nil
end
present = ->(v) { v.to_s.strip.empty? ? 'vide' : 'rempli' }

app = lire("apps?filter[bundleId]=#{BUNDLE}").find { |a| a['attributes']['bundleId'] == BUNDLE }
id = app['id']
puts "APP #{app['attributes'].slice('name', 'primaryLocale', 'contentRightsDeclaration', 'sku').inspect}"
(lire("apps/#{id}/appInfos") || []).each do |info|
  puts "INFO #{info['id']} #{info['attributes'].inspect}"
  %w[primaryCategory secondaryCategory].each { |c| puts "  #{c} : #{lire("appInfos/#{info['id']}/#{c}")&.dig('id').inspect}" }
  puts "  age : #{lire("appInfos/#{info['id']}/ageRatingDeclaration")&.dig('attributes').inspect}"
  (lire("appInfos/#{info['id']}/appInfoLocalizations") || []).each { |l| puts "  TEXTE #{l['id']} #{l['attributes'].inspect}" }
end
(lire("apps/#{id}/appStoreVersions?limit=20") || []).each do |v|
  puts "VERSION #{v['id']} #{v['attributes'].inspect}"
  puts "  build : #{lire("appStoreVersions/#{v['id']}/build")&.dig('attributes', 'version').inspect}"
  examen = lire("appStoreVersions/#{v['id']}/appStoreReviewDetail")
  puts "  examen : #{examen ? examen['attributes'].map { |k, x| "#{k}=#{x == true || x == false ? x : present.(x)}" }.join(' ') : 'absent'}"
  (lire("appStoreVersions/#{v['id']}/appStoreVersionLocalizations") || []).each do |l|
    puts "  TEXTE #{l['id']} #{l['attributes'].transform_values { |x| x.to_s[0, 80] }.inspect}"
    (lire("appStoreVersionLocalizations/#{l['id']}/appScreenshotSets") || []).each do |s|
      puts "    images #{s['attributes']['screenshotDisplayType']} : #{(lire("appScreenshotSets/#{s['id']}/appScreenshots") || []).size}"
    end
  end
end
(lire("builds?filter[app]=#{id}&sort=-uploadedDate&limit=12&include=preReleaseVersion") || []).each do |b|
  p = lire("builds/#{b['id']}/preReleaseVersion")
  puts "BUILD #{b['attributes'].slice('version', 'processingState', 'expired', 'usesNonExemptEncryption', 'uploadedDate').inspect} #{p&.dig('attributes').inspect}"
end
beta = lire("apps/#{id}/betaAppReviewDetail")
puts "CONTACT TESTFLIGHT #{beta && beta['attributes'].map { |k, x| "#{k}=#{x == true || x == false ? x : present.(x)}" }.join(' ')}"
puts "PRIX APP #{lire("apps/#{id}/appPriceSchedule")&.dig('id').inspect}"
puts "PAYS #{lire("apps/#{id}/appAvailabilityV2")&.dig('attributes').inspect}"
puts "ENVOIS #{(lire("reviewSubmissions?filter[app]=#{id}") || []).map { |r| r['attributes'] }.inspect}"
(lire("apps/#{id}/inAppPurchasesV2") || []).each do |a|
  puts "ACHAT #{a['id']} #{a['attributes'].inspect}"
  puts "  image pour Apple : #{lire("/v2/inAppPurchases/#{a['id']}/appStoreReviewScreenshot")&.dig('attributes', 'fileName').inspect}"
  (lire("/v2/inAppPurchases/#{a['id']}/inAppPurchaseLocalizations") || []).each { |l| puts "  #{l['attributes'].inspect}" }
end
