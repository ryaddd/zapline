# Crée ou complète l'achat unique « Zapelio Premium » dans App Store Connect, et ajoute le Mac à la fiche.
# Rien n'est mis en vente : l'achat ne sort qu'avec une version publiée sur l'App Store.
# Sans ENVOYER=true : montre seulement l'état, sans rien changer.
require_relative 'apple'

PRODUIT = 'fr.zapline.app.premium'
PRIX = Float(ENV.fetch('PRIX').tr(',', '.'))
envoyer = ENV['ENVOYER'] == 'true'
$jeton = jeton(ENV.fetch('ASC_KEY_P8'), ENV.fetch('ASC_KEY_ID'), ENV.fetch('ASC_ISSUER_ID'))
lien = ->(type, id) { { data: { type: type, id: id } } }

fiche = appel(:Get, "apps?filter[bundleId]=#{BUNDLE}").find { |a| a['attributes']['bundleId'] == BUNDLE }
abort '::error::Fiche introuvable' unless fiche

mac = appel(:Get, "apps/#{fiche['id']}/appStoreVersions?filter[platform]=MAC_OS")
puts "Mac : #{mac.map { |v| [v['attributes']['versionString'], v['attributes']['appStoreState']] }.inspect}"
chercher = -> { appel(:Get, "apps/#{fiche['id']}/inAppPurchasesV2?filter[productId]=#{PRODUIT}").find { |p| p['attributes']['productId'] == PRODUIT } }
achat = chercher.call
puts "Achat : #{achat ? achat['attributes'].inspect : 'absent'}"
exit unless envoyer

if mac.empty?
  appel(:Post, 'appStoreVersions', { data: { type: 'appStoreVersions', attributes: { platform: 'MAC_OS', versionString: ENV.fetch('VERSION') },
                                             relationships: { app: lien.('apps', fiche['id']) } } })
  puts 'Mac ajouté à la fiche.'
end

achat ||= appel(:Post, '/v2/inAppPurchases', {
  data: { type: 'inAppPurchases', attributes: { name: 'Zapelio Premium', productId: PRODUIT, inAppPurchaseType: 'NON_CONSUMABLE' },
          relationships: { app: lien.('apps', fiche['id']) } }
})
id = achat['id']

TEXTE = 'Listes, hors ligne, replay, petite fenêtre'
textes = appel(:Get, "/v2/inAppPurchases/#{id}/inAppPurchaseLocalizations")
if textes.empty?
  appel(:Post, 'inAppPurchaseLocalizations', {
    data: { type: 'inAppPurchaseLocalizations',
            attributes: { locale: 'fr-FR', name: 'Zapelio Premium', description: TEXTE },
            relationships: { inAppPurchaseV2: lien.('inAppPurchases', id) } }
  })
  puts 'Texte ajouté.'
elsif (ancien = textes.find { |t| t['attributes']['locale'] == 'fr-FR' }) && ancien['attributes']['description'] != TEXTE
  appel(:Patch, "inAppPurchaseLocalizations/#{ancien['id']}", {
    data: { type: 'inAppPurchaseLocalizations', id: ancien['id'], attributes: { description: TEXTE } }
  })
  puts 'Texte changé.'
end

territoires = appel(:Get, 'territories?limit=200').map { |t| { type: 'territories', id: t['id'] } }
appel(:Post, 'inAppPurchaseAvailabilities', {
  data: { type: 'inAppPurchaseAvailabilities', attributes: { availableInNewTerritories: true },
          relationships: { inAppPurchase: lien.('inAppPurchases', id), availableTerritories: { data: territoires } } }
})

# La France sert de référence ; Apple calcule les autres pays.
palier = appel(:Get, "/v2/inAppPurchases/#{id}/pricePoints?filter[territory]=FRA&limit=8000").find { |p| p['attributes']['customerPrice'].to_f == PRIX }
abort "::error::Apple ne propose pas le prix #{PRIX} €" unless palier
appel(:Post, 'inAppPurchasePriceSchedules', {
  data: { type: 'inAppPurchasePriceSchedules',
          relationships: { inAppPurchase: lien.('inAppPurchases', id), baseTerritory: lien.('territories', 'FRA'),
                           manualPrices: { data: [{ type: 'inAppPurchasePrices', id: '${prix}' }] } } },
  included: [{ type: 'inAppPurchasePrices', id: '${prix}', attributes: { startDate: nil },
               relationships: { inAppPurchaseV2: lien.('inAppPurchases', id), inAppPurchasePricePoint: lien.('inAppPurchasePricePoints', palier['id']) } }]
})
puts "Prix : #{palier['attributes']['customerPrice']} €"
puts "Achat : #{chercher.call['attributes'].inspect}"
