# Lire et écrire chez Apple, pour `fiche.rb` et `sortie.rb`.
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
