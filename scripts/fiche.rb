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


VERSION = ENV.fetch('VERSION')
SITE = 'https://claude.ai/artifact/Noszys4Th8LxKxVMjhZsRE'
TEXTES = {
  description: File.read('fiche/description.txt').strip,
  keywords: 'iptv,m3u,tv,player,direct,playlist,streaming,chaînes,guide,programme,replay,hors ligne,mkv,xmltv',
  promotionalText: 'Toutes tes listes dans un lecteur clair et rapide, sur iPhone, iPad et Mac. Zapelio Premium : un seul paiement, accès à vie.',
  supportUrl: SITE
}
NOTE = "Zapelio est un lecteur : il ne contient et ne propose aucun contenu. Pour l'essayer : Réglages, Ajouter une source, puis la liste de démonstration %s. " \
       "L'achat « Zapelio Premium » se trouve dans Réglages, puis Découvrir Premium. Les téléchargements concernent seulement les fichiers de la liste ajoutée " \
       "par l'utilisateur, jamais un service tiers comme YouTube. Le replay dépend du serveur de l'utilisateur.\n\n" \
       "Zapelio is a media player. It ships with no content. To test it: Réglages (Settings), Ajouter une source (Add a source), then the demo playlist above. " \
       "The in-app purchase is in Réglages, Découvrir Premium. Downloads only apply to files from the user's own playlist, never from third-party services."

# Rend true ou le message d'Apple, sans arrêter le reste.
def ecrire(methode, chemin, corps)
  uri = URI("https://api.appstoreconnect.apple.com#{chemin.start_with?('/') ? '' : '/v1/'}#{chemin}")
  requete = Net::HTTP.const_get(methode).new(uri, 'Authorization' => "Bearer #{$jeton}", 'Content-Type' => 'application/json')
  requete.body = corps.to_json
  reponse = Net::HTTP.start(uri.host, uri.port, use_ssl: true) { |h| h.request(requete) }
  json = JSON.parse(reponse.body.to_s.empty? ? '{}' : reponse.body)
  return json['data'] || true if reponse.is_a?(Net::HTTPSuccess)
  $refus = json['errors']&.map { |e| e['detail'] }&.join(' / ')
  nil
end
def modifier(type, id, attributs, liens = nil, nom: type)
  corps = { data: { type: type, id: id, attributes: attributs } }
  corps[:data][:relationships] = liens if liens
  puts ecrire(:Patch, "#{type}/#{id}", corps) ? "OK #{nom}" : "REFUS #{nom} : #{$refus}"
end
def lien(type, id) = { data: { type: type, id: id } }

# Réserve une place, envoie les octets, puis confirme.
def deposer(type, fichier, parent)
  octets = File.binread(fichier)
  place = ecrire(:Post, type, { data: { type: type, attributes: { fileName: File.basename(fichier), fileSize: octets.bytesize }, relationships: parent } })
  return puts("REFUS image #{File.basename(fichier)} : #{$refus}") unless place
  place['attributes']['uploadOperations'].each do |o|
    uri = URI(o['url'])
    requete = Net::HTTP.const_get(o['method'].capitalize).new(uri)
    o['requestHeaders'].each { |h| requete[h['name']] = h['value'] }
    requete.body = octets.byteslice(o['offset'], o['length'])
    r = Net::HTTP.start(uri.host, uri.port, use_ssl: true) { |h| h.request(requete) }
    return puts("REFUS image #{File.basename(fichier)} : #{r.code}") unless r.is_a?(Net::HTTPSuccess)
  end
  modifier(type, place['id'], { uploaded: true, sourceFileChecksum: OpenSSL::Digest::MD5.hexdigest(octets) }, nom: "image #{File.basename(fichier)}")
end

def remplir(app)
  id = app['id']
  # L'app ne contient aucun contenu de tiers : chacun ajoute le sien.
  modifier('apps', id, { contentRightsDeclaration: 'DOES_NOT_USE_THIRD_PARTY_CONTENT' })
  info = lire("apps/#{id}/appInfos").find { |i| i['attributes']['state'] == 'PREPARE_FOR_SUBMISSION' }
  modifier('appInfos', info['id'], {}, { primaryCategory: lien('appCategories', 'ENTERTAINMENT'), secondaryCategory: lien('appCategories', 'PHOTO_AND_VIDEO') })
  texte = lire("appInfos/#{info['id']}/appInfoLocalizations").find { |l| l['attributes']['locale'] == 'fr-FR' }
  modifier('appInfoLocalizations', texte['id'], { name: 'Zapelio : lecteur vidéo', subtitle: 'Tes listes, films et séries', privacyPolicyUrl: SITE })
  age = lire("appInfos/#{info['id']}/ageRatingDeclaration")
  # Zapelio ne montre rien lui-même : « non » et « jamais » partout.
  non = %w[advertising gambling healthOrWellnessTopics lootBox messagingAndChat parentalControls ageAssurance unrestrictedWebAccess userGeneratedContent socialMedia]
  jamais = %w[alcoholTobaccoOrDrugUseOrReferences contests gamblingSimulated gunsOrOtherWeapons medicalOrTreatmentInformation profanityOrCrudeHumor sexualContentGraphicAndNudity
              sexualContentOrNudity horrorOrFearThemes matureOrSuggestiveThemes violenceCartoonOrFantasy violenceRealisticProlongedGraphicOrSadistic violenceRealistic]
  modifier('ageRatingDeclarations', age['id'], non.to_h { |q| [q, false] }.merge(jamais.to_h { |q| [q, 'NONE'] }), nom: 'âge')
  # Questions ajoutées par Apple : on ne connaît pas d'avance la forme de réponse attendue.
  %w[sharedLocation datingAndRelationships socialMediaAgeRestricted].each do |q|
    recu = [false, 'NONE'].find { |v| ecrire(:Patch, "ageRatingDeclarations/#{age['id']}", { data: { type: 'ageRatingDeclarations', id: age['id'], attributes: { q => v } } }) }
    puts "âge #{q} : #{recu.nil? ? "REFUS #{$refus}" : recu}"
  end

  beta = lire("apps/#{id}/betaAppReviewDetail")['attributes']
  liste = beta['notes'].to_s[%r{https?://\S+}].to_s.sub(/[.,;)»]+\z/, '')
  puts "Liste de démonstration : #{liste.empty? ? 'ABSENTE' : 'trouvée'}"
  contact = beta.slice('contactFirstName', 'contactLastName', 'contactPhone', 'contactEmail')
  formats = { 'IOS' => { 'APP_IPHONE_67' => 'iphone', 'APP_IPAD_PRO_3GEN_129' => 'ipad' }, 'MAC_OS' => { 'APP_DESKTOP' => 'mac' } }
  builds = lire("builds?filter[app]=#{id}&filter[preReleaseVersion.version]=#{VERSION}&filter[processingState]=VALID&sort=-uploadedDate&limit=20") || []
  lire("apps/#{id}/appStoreVersions?limit=20").each do |v|
    plateforme = v['attributes']['platform']
    next unless v['attributes']['appVersionState'] == 'PREPARE_FOR_SUBMISSION'
    modifier('appStoreVersions', v['id'], { versionString: VERSION, copyright: '2026 Zapelio', releaseType: 'AFTER_APPROVAL' }, nom: "version #{plateforme}")
    build = builds.find { |b| lire("builds/#{b['id']}/preReleaseVersion")['attributes']['platform'] == plateforme }
    build ? modifier('appStoreVersions', v['id'], {}, { build: lien('builds', build['id']) }, nom: "build #{build['attributes']['version']} #{plateforme}") : puts("build #{plateforme} : pas encore là")
    examen = lire("appStoreVersions/#{v['id']}/appStoreReviewDetail")
    note = contact.merge('demoAccountRequired' => false, 'notes' => format(NOTE, liste))
    if examen
      modifier('appStoreReviewDetails', examen['id'], note, nom: "examen #{plateforme}")
    else
      puts ecrire(:Post, 'appStoreReviewDetails', { data: { type: 'appStoreReviewDetails', attributes: note, relationships: { appStoreVersion: lien('appStoreVersions', v['id']) } } }) ? "OK examen #{plateforme}" : "REFUS examen #{plateforme} : #{$refus}"
    end
    textes = lire("appStoreVersions/#{v['id']}/appStoreVersionLocalizations").find { |l| l['attributes']['locale'] == 'fr-FR' }
    modifier('appStoreVersionLocalizations', textes['id'], TEXTES, nom: "textes #{plateforme}")
    formats[plateforme].each do |format, prefixe|
      jeux = lire("appStoreVersionLocalizations/#{textes['id']}/appScreenshotSets") || []
      jeu = jeux.find { |j| j['attributes']['screenshotDisplayType'] == format } ||
            ecrire(:Post, 'appScreenshotSets', { data: { type: 'appScreenshotSets', attributes: { screenshotDisplayType: format }, relationships: { appStoreVersionLocalization: lien('appStoreVersionLocalizations', textes['id']) } } })
      next puts("REFUS images #{format} : #{$refus}") unless jeu
      deja = (lire("appScreenshotSets/#{jeu['id']}/appScreenshots") || []).map { |i| i['attributes']['fileName'] }
      (Dir["fiche/images/#{prefixe}-*.png"].sort.reject { |f| deja.include?(File.basename(f)) }).each { |f| deposer('appScreenshots', f, { appScreenshotSet: lien('appScreenshotSets', jeu['id']) }) }
    end
  end

  # Gratuite, partout sauf en Chine, où Apple demande une licence locale.
  gratuit = lire("apps/#{id}/appPricePoints?filter[territory]=FRA&limit=200")&.find { |p| p['attributes']['customerPrice'].to_f.zero? }
  ok = gratuit && ecrire(:Post, 'appPriceSchedules', {
    data: { type: 'appPriceSchedules', relationships: { app: lien('apps', id), baseTerritory: lien('territories', 'FRA'), manualPrices: { data: [{ type: 'appPrices', id: '${prix}' }] } } },
    included: [{ type: 'appPrices', id: '${prix}', attributes: { startDate: nil }, relationships: { appPricePoint: lien('appPricePoints', gratuit['id']) } }]
  })
  puts ok ? 'OK app gratuite' : "REFUS prix : #{$refus}"
  unless lire("apps/#{id}/appAvailabilityV2")
    pays = lire('territories?limit=200').map { |t| t['id'] }
    ok = ecrire(:Post, '/v2/appAvailabilities', {
      data: { type: 'appAvailabilities', attributes: { availableInNewTerritories: true },
              relationships: { app: lien('apps', id), territoryAvailabilities: { data: pays.map { |p| { type: 'territoryAvailabilities', id: "${#{p}}" } } } } },
      included: pays.map { |p| { type: 'territoryAvailabilities', id: "${#{p}}", attributes: { available: p != 'CHN' }, relationships: { territory: lien('territories', p) } } }
    })
    puts ok ? "OK #{pays.size - 1} pays" : "REFUS pays : #{$refus}"
  end

  achat = lire("apps/#{id}/inAppPurchasesV2").first
  corps = { data: { type: 'inAppPurchases', id: achat['id'], attributes: { reviewNote: "Achat unique. Dans l'app : Réglages, puis Découvrir Premium. / One-time purchase: Settings (Réglages), Découvrir Premium." } } }
  puts ecrire(:Patch, "/v2/inAppPurchases/#{achat['id']}", corps) ? 'OK note achat' : "REFUS note achat : #{$refus}"
  unless lire("/v2/inAppPurchases/#{achat['id']}/appStoreReviewScreenshot")
    deposer('inAppPurchaseAppStoreReviewScreenshots', 'fiche/images/achat.png', { inAppPurchaseV2: lien('inAppPurchases', achat['id']) })
  end
end

app = lire("apps?filter[bundleId]=#{BUNDLE}").find { |a| a['attributes']['bundleId'] == BUNDLE }
remplir(app) if ENV['ENVOYER'] == 'true'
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
# Le vendeur affiché est le titulaire du compte : on dit seulement si c'est la personne du contact, jamais son nom.
certificats = (lire('certificates?limit=50') || []).filter_map { |c| c['attributes']['certificateContent'] }
vendeurs = certificats.filter_map { |c| OpenSSL::X509::Certificate.new(Base64.decode64(c)).subject.to_a.find { |k, _, _| k == 'O' }&.at(1) }.map { |v| v.dup.force_encoding('UTF-8') }.uniq
nom = beta && beta['attributes']['contactLastName'].to_s.downcase
puts "TITULAIRE #{certificats.size} certificats, #{vendeurs.map { |v| !nom.to_s.empty? && v.downcase.include?(nom) ? 'personne du contact (compte individuel)' : 'autre nom que le contact' }.inspect}"
puts "PRIX APP #{lire("apps/#{id}/appPriceSchedule")&.dig('id').inspect}"
puts "PAYS #{lire("apps/#{id}/appAvailabilityV2")&.dig('attributes').inspect}"
puts "ENVOIS #{(lire("reviewSubmissions?filter[app]=#{id}") || []).map { |r| r['attributes'] }.inspect}"
(lire("apps/#{id}/inAppPurchasesV2") || []).each do |a|
  puts "ACHAT #{a['id']} #{a['attributes'].inspect}"
  puts "  image pour Apple : #{lire("/v2/inAppPurchases/#{a['id']}/appStoreReviewScreenshot")&.dig('attributes', 'fileName').inspect}"
  (lire("/v2/inAppPurchases/#{a['id']}/inAppPurchaseLocalizations") || []).each { |l| puts "  #{l['attributes'].inspect}" }
end
