# Arrête définitivement d'anciennes versions TestFlight, données sous la forme « 0.4.2:6 0.4.3:7 ».
require_relative 'apple'

demandes = ENV.fetch('VERSIONS').split.map { |v| v.split(':') }
abort '::error::Format attendu : 0.4.2:6' if demandes.empty? || demandes.any? { |d| d.size != 2 }
$jeton = jeton(ENV.fetch('ASC_KEY_P8'), ENV.fetch('ASC_KEY_ID'), ENV.fetch('ASC_ISSUER_ID'))
fiche = appel(:Get, "apps?filter[bundleId]=#{BUNDLE}").find { |a| a['attributes']['bundleId'] == BUNDLE }
abort '::error::Fiche introuvable' unless fiche

lire = lambda do
  appel(:Get, "builds?filter[app]=#{fiche['id']}&sort=-uploadedDate&limit=20").map do |b|
    { id: b['id'], numero: b['attributes']['version'], finie: b['attributes']['expired'],
      nom: appel(:Get, "builds/#{b['id']}/preReleaseVersion")['attributes']['version'],
      etat: appel(:Get, "builds/#{b['id']}/buildBetaDetail")['attributes']['externalBuildState'] }
  end
end
versions = lire.call
# Tout vérifier avant de toucher à quoi que ce soit : on ne peut pas revenir en arrière.
cibles = demandes.map do |nom, numero|
  versions.find { |v| v[:nom] == nom && v[:numero] == numero } || abort("::error::#{nom} (#{numero}) introuvable")
end
restantes = versions - cibles
abort '::error::La dernière version ne se retire pas' if cibles.include?(versions.first)
abort '::error::Les amis n’auraient plus aucune version' if restantes.none? { |v| v[:etat] == 'IN_BETA_TESTING' && !v[:finie] }

cibles.reject { |v| v[:finie] }.each do |v|
  appel(:Patch, "builds/#{v[:id]}", { data: { type: 'builds', id: v[:id], attributes: { expired: true } } })
  puts "Retirée : #{v[:nom]} (#{v[:numero]})"
end
lire.call.each { |v| puts "#{v[:nom]} (#{v[:numero]}) expirée=#{v[:finie]} externe=#{v[:etat]}" }
