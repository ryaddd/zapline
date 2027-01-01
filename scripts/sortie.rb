# Après la première sortie. ACTION :
#   misajour  : prépare la version du projet sur la fiche iPhone et iPad, sans l'envoyer à Apple ;
#   soumettre : envoie cette version à la vérification d'Apple ;
#   codes     : crée un code Premium gratuit pour deux personnes. Le journal est public : le code n'y sort que chiffré.
require_relative 'outils'
require 'securerandom'

MODIFIABLES = %w[PREPARE_FOR_SUBMISSION DEVELOPER_REJECTED REJECTED METADATA_REJECTED INVALID_BINARY].freeze
VERSION = File.read('Zapline.xcodeproj/project.pbxproj')[/MARKETING_VERSION = ([\d.]+);/, 1]
app = lire("apps?filter[bundleId]=#{BUNDLE}").find { |a| a['attributes']['bundleId'] == BUNDLE }
ID = app['id']

def versions = lire("apps/#{ID}/appStoreVersions?filter[platform]=IOS&limit=20") || []

def misajour
  v = versions.find { |x| MODIFIABLES.include?(x['attributes']['appVersionState']) } ||
      ecrire(:Post, 'appStoreVersions', { data: { type: 'appStoreVersions', attributes: { platform: 'IOS', versionString: VERSION, copyright: '2026 Zapelio', releaseType: 'AFTER_APPROVAL' },
                                                  relationships: { app: lien('apps', ID) } } })
  abort "::error::Version refusée : #{$refus}" unless v
  modifier('appStoreVersions', v['id'], { versionString: VERSION, releaseType: 'AFTER_APPROVAL' }, nom: "version #{VERSION}")
  build = lire("builds?filter[app]=#{ID}&filter[preReleaseVersion.version]=#{VERSION}&filter[preReleaseVersion.platform]=IOS&filter[processingState]=VALID&sort=-uploadedDate&limit=1")&.first
  abort "::error::Aucune version #{VERSION} reçue par Apple" unless build
  modifier('appStoreVersions', v['id'], {}, { build: lien('builds', build['id']) }, nom: "build #{build['attributes']['version']}")
  textes = lire("appStoreVersions/#{v['id']}/appStoreVersionLocalizations")
  textes.each { |t| modifier('appStoreVersionLocalizations', t['id'], { whatsNew: File.read('fiche/nouveautes.txt').strip }, nom: "nouveautés #{t['attributes']['locale']}") }
  montrer(v['id'])
end

def montrer(id)
  v = lire("appStoreVersions/#{id}")
  puts "VERSION #{v['attributes'].slice('versionString', 'platform', 'appVersionState', 'releaseType').inspect} build #{lire("appStoreVersions/#{id}/build")&.dig('attributes', 'version')}"
  examen = lire("appStoreVersions/#{id}/appStoreReviewDetail")
  puts "examen : #{examen ? examen['attributes'].map { |k, x| "#{k}=#{x.to_s.strip.empty? ? 'vide' : 'rempli'}" }.join(' ') : 'absent'}"
  lire("appStoreVersions/#{id}/appStoreVersionLocalizations").each do |t|
    a = t['attributes']
    puts "TEXTE #{a['locale']} description #{a['description'].to_s.size} caractères, aide #{a['supportUrl']}\n#{a['whatsNew']}"
    (lire("appStoreVersionLocalizations/#{t['id']}/appScreenshotSets") || []).each { |s| puts "images #{s['attributes']['screenshotDisplayType']} : #{(lire("appScreenshotSets/#{s['id']}/appScreenshots") || []).size}" }
  end
end

def soumettre
  v = versions.find { |x| MODIFIABLES.include?(x['attributes']['appVersionState']) && x['attributes']['versionString'] == VERSION }
  abort "::error::La #{VERSION} n'est pas prête" unless v
  envoi = (lire("reviewSubmissions?filter[app]=#{ID}&filter[platform]=IOS&filter[state]=READY_FOR_REVIEW") || []).first ||
          ecrire(:Post, 'reviewSubmissions', { data: { type: 'reviewSubmissions', attributes: { platform: 'IOS' }, relationships: { app: lien('apps', ID) } } })
  abort "::error::Envoi refusé : #{$refus}" unless envoi
  if (lire("reviewSubmissions/#{envoi['id']}/items") || []).empty?
    ecrire(:Post, 'reviewSubmissionItems', { data: { type: 'reviewSubmissionItems', relationships: { reviewSubmission: lien('reviewSubmissions', envoi['id']), appStoreVersion: lien('appStoreVersions', v['id']) } } }) ||
      abort("::error::Version non jointe : #{$refus}")
  end
  modifier('reviewSubmissions', envoi['id'], { submitted: true }, nom: 'envoi à Apple')
  montrer(v['id'])
end

def codes
  certificat = OpenSSL::X509::Certificate.new(Base64.decode64(ENV.fetch('CERTIFICAT')))
  achat = lire("apps/#{ID}/inAppPurchasesV2").first
  offre = (lire("/v2/inAppPurchases/#{achat['id']}/offerCodes") || []).find { |o| o['attributes']['name'] == 'Proches' }
  unless offre
    pays = lire('territories?limit=200').map { |t| t['id'] }
    file = Queue.new.tap { |q| pays.each { |p| q << p } }
    gratuits = {}
    8.times.map { Thread.new { while (p = (file.pop(true) rescue nil))
      points = lire("/v2/inAppPurchases/#{achat['id']}/pricePoints?filter[territory]=#{p}&limit=8000") || []
      zero = points.find { |x| x['attributes']['customerPrice'].to_f.zero? }
      gratuits[p] = zero['id'] if zero
    end } }.each(&:join)
    puts "Gratuit possible dans #{gratuits.size} pays sur #{pays.size}, France : #{gratuits.key?('FRA')}"
    abort '::error::Pas de prix gratuit en France' unless gratuits.key?('FRA')
    offre = ecrire(:Post, 'inAppPurchaseOfferCodes', {
      data: { type: 'inAppPurchaseOfferCodes', attributes: { name: 'Proches', customerEligibilities: %w[NON_SPENDER ACTIVE_SPENDER CHURNED_SPENDER] },
              relationships: { inAppPurchase: lien('inAppPurchases', achat['id']), prices: { data: gratuits.keys.map { |p| { type: 'inAppPurchaseOfferPrices', id: "${#{p}}" } } } } },
      included: gratuits.map { |p, z| { type: 'inAppPurchaseOfferPrices', id: "${#{p}}", relationships: { territory: lien('territories', p), pricePoint: lien('inAppPurchasePricePoints', z) } } }
    })
    abort "::error::Offre refusée : #{$refus}" unless offre
  end
  puts "OFFRE #{offre['attributes'].inspect}"
  code = "ZAPELIO#{Array.new(8) { 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789'[SecureRandom.random_number(32)] }.join}"
  puts "::add-mask::#{code}"
  recu = ecrire(:Post, 'inAppPurchaseOfferCodeCustomCodes', { data: { type: 'inAppPurchaseOfferCodeCustomCodes', attributes: { customCode: code, numberOfCodes: 2 },
                                                                     relationships: { offerCode: lien('inAppPurchaseOfferCodes', offre['id']) } } })
  abort "::error::Code refusé : #{$refus.to_s.gsub(code, '…')}" unless recu
  puts "CODE #{recu['attributes'].reject { |k, _| k == 'customCode' }.inspect}"
  puts "CHIFFRE #{Base64.strict_encode64(certificat.public_key.public_encrypt(code))}"
end

case ENV.fetch('ACTION')
when 'misajour' then misajour
when 'soumettre' then soumettre
when 'codes' then codes
end
