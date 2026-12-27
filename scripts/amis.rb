# Propose une version déjà envoyée au groupe de testeurs « amis », puis la soumet à la validation TestFlight.
# Sans ENVOYER=true : montre seulement l'état, sans rien changer.
require_relative 'apple'

GROUPE = 'amis'
numero = ENV.fetch('NUMERO')
envoyer = ENV['ENVOYER'] == 'true'
$jeton = jeton(ENV.fetch('ASC_KEY_P8'), ENV.fetch('ASC_KEY_ID'), ENV.fetch('ASC_ISSUER_ID'))

fiche = appel(:Get, "apps?filter[bundleId]=#{BUNDLE}").find { |a| a['attributes']['bundleId'] == BUNDLE }
abort '::error::Fiche introuvable' unless fiche
groupe = appel(:Get, "apps/#{fiche['id']}/betaGroups?limit=50").find { |g| g['attributes']['name'] == GROUPE }
abort "::error::Groupe « #{GROUPE} » introuvable" unless groupe && !groupe['attributes']['isInternalGroup']

versions = appel(:Get, "builds?filter[app]=#{fiche['id']}&sort=-uploadedDate&limit=10")
version = versions.find { |v| v['attributes']['version'] == numero }
abort "::error::Version #{numero} introuvable" unless version

etat = lambda do
  du_groupe = appel(:Get, "betaGroups/#{groupe['id']}/builds?limit=50").map { |v| v['id'] }
  versions.each do |v|
    detail = appel(:Get, "builds/#{v['id']}/buildBetaDetail")['attributes']
    nom = appel(:Get, "builds/#{v['id']}/preReleaseVersion")['attributes']['version']
    puts "#{nom} (#{v['attributes']['version']}) #{v['attributes']['processingState']} externe=#{detail['externalBuildState']} " \
         "annonce=#{detail['autoNotifyEnabled']} #{GROUPE}=#{du_groupe.include?(v['id'])}"
  end
  du_groupe
end
du_groupe = etat.call
textes = appel(:Get, "builds/#{version['id']}/betaBuildLocalizations")
puts "À tester : #{textes.map { |t| [t['attributes']['locale'], t['attributes']['whatsNew']] }.inspect}"
exit unless envoyer

unless du_groupe.include?(version['id'])
  appel(:Post, "betaGroups/#{groupe['id']}/relationships/builds", { data: [{ type: 'builds', id: version['id'] }] })
  puts 'Ajoutée au groupe.'
end
detail = appel(:Get, "builds/#{version['id']}/buildBetaDetail")
if detail['attributes']['externalBuildState'] == 'READY_FOR_BETA_SUBMISSION'
  appel(:Post, 'betaAppReviewSubmissions',
        { data: { type: 'betaAppReviewSubmissions', relationships: { build: { data: { type: 'builds', id: version['id'] } } } } })
  puts 'Soumise à la validation.'
end
sleep 5
etat.call
