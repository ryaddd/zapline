# Prépare le compte Apple avant un envoi : enregistre l'identifiant de l'app, puis vérifie que sa fiche existe.
# La fiche elle-même ne peut se créer que sur le site App Store Connect.
require 'base64'
require 'json'
require 'net/http'
require 'openssl'

BUNDLE = 'fr.zapline.app'

def jeton(cle, id, emetteur, maintenant = Time.now.to_i)
  b64 = ->(s) { Base64.urlsafe_encode64(s, padding: false) }
  corps = [{ alg: 'ES256', kid: id, typ: 'JWT' },
           { iss: emetteur, iat: maintenant, exp: maintenant + 600, aud: 'appstoreconnect-v1' }].map { |h| b64.(h.to_json) }.join('.')
  der = OpenSSL::PKey.read(cle).sign('SHA256', corps)
  # Apple attend les deux nombres de la signature bout à bout, sur 32 octets chacun.
  brut = OpenSSL::ASN1.decode(der).value.map { |n| n.value.to_s(2).rjust(32, "\0") }.join
  "#{corps}.#{b64.(brut)}"
end

def appel(methode, chemin, corps = nil)
  # Un chemin qui commence par « / » porte déjà sa version, comme « /v2/inAppPurchases ».
  uri = URI("https://api.appstoreconnect.apple.com#{chemin.start_with?('/') ? '' : '/v1/'}#{chemin}")
  requete = Net::HTTP.const_get(methode).new(uri, 'Authorization' => "Bearer #{$jeton}", 'Content-Type' => 'application/json')
  requete.body = corps.to_json if corps
  reponse = Net::HTTP.start(uri.host, uri.port, use_ssl: true) { |h| h.request(requete) }
  json = JSON.parse(reponse.body.to_s.empty? ? '{}' : reponse.body)
  return json['data'] if reponse.is_a?(Net::HTTPSuccess)
  abort "::error::Apple répond #{reponse.code} : #{json['errors']&.map { |e| e['detail'] }&.join(' / ')}"
end

if $PROGRAM_NAME == __FILE__
  $jeton = jeton(ENV.fetch('ASC_KEY_P8'), ENV.fetch('ASC_KEY_ID'), ENV.fetch('ASC_ISSUER_ID'))
  # Le filtre d'Apple accepte aussi les identifiants qui commencent pareil : on compare en entier.
  connus = appel(:Get, "bundleIds?filter[identifier]=#{BUNDLE}&limit=200")
  if connus.none? { |b| b['attributes']['identifier'] == BUNDLE }
    appel(:Post, 'bundleIds', { data: { type: 'bundleIds', attributes: { identifier: BUNDLE, name: 'Zapelio', platform: 'IOS' } } })
    puts 'Identifiant enregistré.'
  else
    puts 'Identifiant déjà enregistré.'
  end
  fiche = appel(:Get, "apps?filter[bundleId]=#{BUNDLE}").find { |a| a['attributes']['bundleId'] == BUNDLE }
  abort '::error::Fiche App Store Connect manquante : à créer sur https://appstoreconnect.apple.com/apps' unless fiche
  puts "Fiche trouvée : #{fiche['attributes']['name']}"
end
