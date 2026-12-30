import StoreKitTest
import XCTest

/// Gratuit et payant, sur iPhone et iPad simulés. Les achats passent par la boutique simulée d'Apple.
/// `TEST_RUNNER_FICHIERS` donne l'adresse où trouver les fichiers de `Tests/Media`.
final class PremiumTests: XCTestCase {
    private var app = XCUIApplication()
    private var store: SKTestSession!
    private let files = ProcessInfo.processInfo.environment["FICHIERS"] ?? "http://127.0.0.1:8765"

    override func setUpWithError() throws {
        continueAfterFailure = false
        // Chaque essai repart d'un compte qui n'a rien acheté.
        store = try SKTestSession(configurationFileNamed: "Zapelio")
        store.resetToDefaultState()
        store.clearTransactions()
        store.disableDialogs = true
        XCUIDevice.shared.orientation = .portrait
    }

    private func launch(_ arguments: String...) {
        app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(fr)", "-AppleLocale", "fr_FR", "-demo"] + arguments
        app.launch()
    }

    private func photo(_ name: String) {
        let device = UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone"
        let image = XCUIScreen.main.screenshot().image
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let data = UIGraphicsImageRenderer(size: image.size, format: format).jpegData(withCompressionQuality: 0.6) { _ in image.draw(at: .zero) }
        print("CAPTURE:\(device)-\(name):\(data.base64EncodedString())")
    }

    private func tap(_ label: String) {
        let button = app.buttons[label].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 20), "« \(label) » est absent")
        button.tap()
    }

    private func openFirstMovie() {
        let card = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Marée haute")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 20))
        card.tap()
    }

    private func addSecondSource() {
        let address = app.textFields["Lien de la playlist"]
        XCTAssertTrue(address.waitForExistence(timeout: 10), "Le formulaire d'ajout ne s'ouvre pas")
        address.tap()
        address.typeText("\(files)/liste.m3u")
        tap("Ajouter")
        let added = app.buttons["Supprimer \(URL(string: files)?.host ?? "")"].waitForExistence(timeout: 40)
        if !added {
            photo("liste-refusee")
            print("error: à l'écran :", app.staticTexts.allElementsBoundByIndex.map(\.label), address.exists ? address.value ?? "" : "")
        }
        XCTAssertTrue(added, "La deuxième liste n'est pas ajoutée")
        XCTAssertTrue(app.buttons["Supprimer Démo"].exists, "La première liste a disparu")
    }

    func testGratuitDeuxiemeListeRefusee() {
        launch("-ecran=Réglages")
        tap("Ajouter une source")
        XCTAssertTrue(app.staticTexts["Zapelio Premium"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Restaurer mon achat"].waitForExistence(timeout: 20))
        XCTAssertFalse(app.textFields["Lien de la playlist"].exists)
    }

    func testGratuitTelechargementRefuse() {
        launch("-ecran=Films")
        openFirstMovie()
        tap("Télécharger")
        XCTAssertTrue(app.buttons["Restaurer mon achat"].waitForExistence(timeout: 20))
        tap("Fermer")
        XCTAssertTrue(app.buttons["Télécharger"].waitForExistence(timeout: 5), "Le téléchargement est parti sans Premium")
    }

    private func button(containing text: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    /// De l'accueil au film d'hier soir : visible en gratuit, lisible seulement en Premium.
    private func openYesterdayFilm() {
        button(containing: "Guide et replay").tap()
        let yesterday = app.buttons["Hier"].firstMatch
        XCTAssertTrue(yesterday.waitForExistence(timeout: 20), "Le jour d'hier est absent")
        sleep(1)
        photo("guide-aujourdhui")
        yesterday.tap()
        let channel = button(containing: "Ciné Nuit")
        XCTAssertTrue(channel.waitForExistence(timeout: 10), "La chaîne est absente")
        photo("guide-hier")
        channel.tap()
        // Le film change chaque jour : on le reconnaît à sa place, celle du soir.
        let titles = ["Le dernier phare", "Les vagabonds", "Orage", "Abysses", "Retour à Brume", "Contre-jour", "Dernier métro pour l'aube"]
        let film = app.buttons.matching(NSPredicate(format: "label IN %@", titles.map { "Revoir " + $0 })).firstMatch
        XCTAssertTrue(film.waitForExistence(timeout: 10), "Le film du soir est absent")
        sleep(1)
        photo("guide-chaine")
        film.tap()
    }

    func testGuideRecherche() {
        launch("-ecran=Guide et replay")
        let field = app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 20), "Le champ de recherche est absent")
        field.tap()
        field.typeText("terres")
        XCTAssertTrue(app.staticTexts["À revoir"].waitForExistence(timeout: 10), "Rien n'est trouvé")
        photo("guide-recherche")
        button(containing: "Terres sauvages").tap()
        XCTAssertTrue(app.buttons["Fermer"].waitForExistence(timeout: 10), "La fiche ne s'ouvre pas")
        photo("guide-fiche")
    }

    func testGratuitReplayRefuse() {
        launch()
        openYesterdayFilm()
        XCTAssertTrue(app.staticTexts["Le replay fait partie de Premium. Le guide reste gratuit."].waitForExistence(timeout: 20), "L'offre ne s'ouvre pas")
        photo("guide-offre")
    }

    /// Un replay arrive sans durée et sans pouvoir s'y déplacer, comme chez la plupart des fournisseurs.
    func testReplayAvancer() {
        launch("-demoPremium", "-demoCommandes", "-demoReplayServeur=http://127.0.0.1:8765/live/tnt.ts")
        let position = app.staticTexts["position"]
        func expect(_ format: String, _ message: String) {
            let done = XCTNSPredicateExpectation(predicate: NSPredicate(format: format), object: position)
            XCTAssertEqual(XCTWaiter.wait(for: [done], timeout: 40), .completed, "\(message) : \(position.exists ? position.label : "absent")")
        }
        expect("label >= '0:02' AND label < '0:59'", "Le replay ne démarre pas")
        XCTAssertTrue(app.staticTexts["2:00:00"].exists, "La durée de l'émission est absente")
        let forward = app.buttons["Avancer de 60 secondes"].firstMatch
        forward.tap()
        forward.tap()
        expect("label >= '2:02' AND label < '2:59'", "Le replay n'avance pas")
        photo("replay-avance")
        app.buttons["Reculer de 60 secondes"].firstMatch.tap()
        expect("label >= '1:02' AND label < '1:59'", "Le replay ne recule pas")
        app.sliders["Position"].firstMatch.adjust(toNormalizedSliderPosition: 0.4)
        // Le simulateur pose le doigt à peu près : une place vers le milieu suffit.
        expect(#"label MATCHES '([2-5][0-9]|1:[0-2][0-9]):[0-9]{2}'"#, "La barre ne déplace pas le replay")
    }

    func testPremiumReplay() {
        launch("-demoPremium", "-demoCommandes")
        openYesterdayFilm()
        XCTAssertTrue(app.buttons["Audio, sous-titres et image"].waitForExistence(timeout: 20), "Le lecteur ne s'ouvre pas")
        sleep(4)
        photo("guide-lecture")
    }

    /// Le simulateur n'a pas d'app de mail : l'adresse doit alors être proposée.
    func testSignalerUnProbleme() {
        launch("-ecran=Réglages")
        XCTAssertTrue(app.buttons["Découvrir Premium"].waitForExistence(timeout: 20))
        // Plus bas que l'écran d'un iPhone : il faut descendre.
        if !app.buttons["Signaler un problème"].exists { app.swipeUp() }
        tap("Signaler un problème")
        XCTAssertTrue(app.buttons["Copier l'adresse"].waitForExistence(timeout: 10), "Aucune adresse proposée")
        photo("aide")
        tap("Copier l'adresse")
        if !app.buttons["Confidentialité"].isHittable { app.swipeUp() }
        tap("Confidentialité")
        XCTAssertTrue(app.staticTexts["L'achat Premium"].waitForExistence(timeout: 10), "La politique de confidentialité ne s'ouvre pas")
        photo("confidentialite")
        tap("Fermer")
    }

    func testPremiumPlusieursListes() {
        launch("-ecran=Réglages", "-demoPremium")
        XCTAssertTrue(app.staticTexts["Premium est actif"].waitForExistence(timeout: 20))
        tap("Ajouter une source")
        addSecondSource()
        photo("deux-listes")
        // Retour à l'accueil, puis choix d'une seule des deux listes.
        app.navigationBars.buttons.firstMatch.tap()
        tap("Changer de liste")
        photo("changer-de-liste")
        tap("Démo")
        tap("Changer de liste")
        XCTAssertTrue(app.buttons["Démo"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Démo"].isSelected, "La liste n'a pas changé")
    }

    func testPremiumTelechargement() {
        launch("-ecran=Films", "-demoPremium", "-demoServeur=\(files)/demo.mp4")
        openFirstMovie()
        tap("Télécharger")
        XCTAssertFalse(app.buttons["Restaurer mon achat"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["Télécharger"].exists, "Le téléchargement n'est pas parti")
        // Le vrai fichier doit arriver jusqu'au bout, puis se retrouver dans « Hors ligne ».
        let arrived = app.buttons["Téléchargé"].waitForExistence(timeout: 120)
        if !arrived {
            photo("telechargement-bloque")
            print("error: à l'écran :", app.buttons.allElementsBoundByIndex.map(\.label))
        }
        XCTAssertTrue(arrived, "Le téléchargement n'arrive pas au bout")
        photo("telechargement")
    }

    /// Du refus à la deuxième liste, en achetant pour de faux ; puis l'achat est retrouvé au lancement suivant.
    func testAchatDebloqueTout() throws {
        launch("-ecran=Réglages")
        tap("Ajouter une source")
        let buy = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Débloquer pour")).firstMatch
        XCTAssertTrue(buy.waitForExistence(timeout: 30), "Le prix ne s'affiche pas")
        photo("offre")
        buy.tap()
        addSecondSource()
        launch("-ecran=Réglages")
        XCTAssertTrue(app.staticTexts["Premium est actif"].waitForExistence(timeout: 20), "L'achat est oublié au redémarrage")
        // Remboursé : on revient à la version gratuite.
        for transaction in store.allTransactions() { try store.refundTransaction(identifier: transaction.identifier) }
        XCTAssertTrue(app.buttons["Découvrir Premium"].waitForExistence(timeout: 20), "Premium reste actif après un remboursement")
    }
}
