# Après la première sortie. ACTION :
#   avis      : lit les avis de l'App Store et les retours TestFlight, chiffrés dans le journal public ;
#   misajour  : prépare la version du projet sur la fiche iPhone et iPad, sans l'envoyer à Apple ;
#   soumettre : envoie cette version à la vérification d'Apple ;
#   codes     : crée des codes Premium gratuits à donner. Le journal est public : ils n'y sortent que chiffrés.
require_relative 'outils'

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
  # Apple impose au moins 500 codes : à usage unique, ceux qui ne sont pas donnés ne servent à personne.
  lot = (lire("inAppPurchaseOfferCodes/#{offre['id']}/oneTimeUseCodes") || []).find { |l| l['attributes']['active'] } ||
        ecrire(:Post, 'inAppPurchaseOfferCodeOneTimeUseCodes', { data: { type: 'inAppPurchaseOfferCodeOneTimeUseCodes', attributes: { numberOfCodes: 500, expirationDate: (Time.now + 170 * 86_400).strftime('%Y-%m-%d') },
                                                                         relationships: { offerCode: lien('inAppPurchaseOfferCodes', offre['id']) } } })
  abort "::error::Codes refusés : #{$refus}" unless lot
  puts "LOT #{lot['attributes'].inspect}"
  uri = URI("https://api.appstoreconnect.apple.com/v1/inAppPurchaseOfferCodeOneTimeUseCodes/#{lot['id']}/values")
  liste = []
  12.times do
    r = Net::HTTP.start(uri.host, uri.port, use_ssl: true) { |h| h.get(uri.request_uri, 'Authorization' => "Bearer #{$jeton}", 'Accept' => 'text/csv') }
    liste = r.body.to_s.scan(/\b[A-Z0-9]{12,24}\b/) if r.is_a?(Net::HTTPSuccess)
    break if liste.any?
    puts "  codes pas encore prêts (#{r.code})"
    sleep 10
  end
  abort '::error::Codes illisibles' if liste.empty?
  puts "#{liste.size} codes reçus"
  puts "CHIFFRE #{Base64.strict_encode64(certificat.public_key.public_encrypt(liste.first(6).join(' ')))}"
end

def avis
  certificat = OpenSSL::X509::Certificate.new(Base64.decode64(ENV.fetch('CERTIFICAT')))
  tout = {
    avis: lire("apps/#{ID}/customerReviews?sort=-createdDate&limit=200"),
    testflight: lire("apps/#{ID}/betaFeedbackScreenshotSubmissions?limit=200"),
    plantages: lire("apps/#{ID}/betaFeedbackCrashSubmissions?limit=200")
  }
  # Ni adresse ni lien d'image : seulement ce qui sert à lire le retour.
  lisible = tout.transform_values { |l| l&.map { |x| x['attributes'].slice('rating', 'title', 'body', 'reviewerNickname', 'territory', 'createdDate', 'comment', 'deviceModel', 'osVersion', 'appPlatform') } }
  puts "NOMBRES #{lisible.transform_values { |l| l ? l.size : 'illisible' }.inspect}"
  puts "CHIFFRE #{Base64.strict_encode64(OpenSSL::PKCS7.encrypt([certificat], lisible.to_json, OpenSSL::Cipher.new('aes-256-cbc'), OpenSSL::PKCS7::BINARY).to_der)}"
end

case ENV.fetch('ACTION')
when 'avis' then avis
when 'misajour' then misajour
when 'soumettre' then soumettre
when 'codes' then codes
end
