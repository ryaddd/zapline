import XCTest

/// Gestes essayés sur le simulateur iPhone, avec les données de démonstration.
final class GestesTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    private func launch(_ arguments: String...) -> XCUIApplication { launch(arguments) }

    private func launch(_ arguments: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(fr)", "-AppleLocale", "fr_FR", "-demo"] + arguments
        app.launch()
        return app
    }

    private func button(_ start: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", start)).firstMatch
    }

    /// Descend dans la liste placée à cette largeur de l'écran, puis vérifie qu'elle ne remonte pas toute seule.
    private func scroll(to target: XCUIElement, at x: CGFloat, in app: XCUIApplication) {
        for _ in 0..<20 where !(target.exists && target.isHittable) {
            app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.85))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.35)))
        }
        XCTAssertTrue(target.exists && target.isHittable, "La liste ne descend pas")
        sleep(4)
        XCTAssertTrue(target.exists && target.isHittable, "La liste est remontée toute seule")
    }

    /// Écrit une capture dans le journal, comme celles de `apps.yml`.
    private func photo(_ name: String) {
        let image = XCUIScreen.main.screenshot().image
        let size = CGSize(width: image.size.width, height: image.size.height)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let data = UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.6) { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        print("CAPTURE:\(name):\(data.base64EncodedString())")
    }

    func testRetirerDeReprendre() {
        let app = launch()
        let cross = app.buttons["Retirer Les îles de Reprendre"].firstMatch
        XCTAssertTrue(button("Séries", in: app).waitForExistence(timeout: 20))
        for _ in 0..<6 where !(cross.exists && cross.isHittable) { app.swipeUp() }
        XCTAssertTrue(cross.isHittable, "La croix n'est pas visible")
        photo("reprendre-avant")
        cross.tap()
        let confirm = app.buttons["Retirer"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        sleep(1)
        photo("reprendre-question")
        confirm.tap()
        XCTAssertTrue(cross.waitForNonExistence(timeout: 5), "La série est restée, ou son autre épisode a pris sa place")
        XCTAssertTrue(app.staticTexts["Reprendre"].exists)
        photo("reprendre-apres")
    }

    func testBouquetsPageDirectCouche() {
        let app = launch("-ecran=Direct", "-demoBouquets")
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(button("Bouquet 01", in: app).waitForExistence(timeout: 20) || button("Toutes", in: app).exists)
        let last = button("Bouquet 40", in: app)
        // Sur iPad, le menu de l'app occupe le bord gauche : on vise la colonne des bouquets elle-même.
        photo("bouquets-avant")
        let first = button("Bouquet 01", in: app)
        scroll(to: last, at: first.frame.midX / app.frame.width, in: app)
        last.tap()
        XCTAssertTrue(app.staticTexts["Chaîne 40"].waitForExistence(timeout: 5))
        photo("geste-direct-couche")
    }

    func testBouquetsLecteur() {
        for (orientation, x) in [(UIDeviceOrientation.landscapeLeft, 0.75), (.portrait, 0.5)] {
            let app = launch("-demoPlayer", "-demoBouquets", "-demoListe")
            XCUIDevice.shared.orientation = orientation
            let menu = button("Changer de catégorie", in: app)
            XCTAssertTrue(menu.waitForExistence(timeout: 20))
            sleep(2)
            menu.tap()
            let last = button("Bouquet 40", in: app)
            scroll(to: last, at: x, in: app)
            photo(orientation == .portrait ? "geste-lecteur-debout" : "geste-lecteur-couche")
            last.tap()
            XCTAssertTrue(app.staticTexts["Chaîne 40"].waitForExistence(timeout: 5))
        }
    }

    func testTailleDesSousTitresGardeLaPosition() {
        let app = launch("-demoEpisode", "-demoSousTitres", "-demoCommandes")
        let open = button("Audio, sous-titres et image", in: app)
        XCTAssertTrue(open.waitForExistence(timeout: 20))
        sleep(8)
        open.tap()
        let large = button("Très grande", in: app)
        XCTAssertTrue(large.waitForExistence(timeout: 5))
        // Les commandes se masquent après 3,5 secondes ; les réglages doivent rester.
        sleep(5)
        XCTAssertTrue(large.isHittable, "Les réglages ont disparu")
        large.tap()
        button("Fermer les réglages", in: app).tap()
        let position = app.staticTexts["position"]
        XCTAssertTrue(position.waitForExistence(timeout: 5))
        let seconds = Int(position.label.split(separator: ":").last ?? "") ?? 0
        photo("geste-sous-titres")
        XCTAssertGreaterThanOrEqual(seconds, 8, "La lecture est repartie de zéro")
        // Sur un simulateur lent, la vidéo de 30 secondes est déjà finie : l'épisode suivant part, à zéro.
        guard seconds < 20 else { return }
        sleep(4)
        let later = Int(position.label.split(separator: ":").last ?? "") ?? 0
        XCTAssertGreaterThanOrEqual(later, 8, "La lecture est repartie de zéro")
    }

    /// L'épisode de démonstration dure 30 secondes.
    func testEpisodeSuivantToutSeul() { suivant() }

    func testEpisodeSuivantToutSeulAvecVLC() { suivant("-demoSousTitres") }

    private func suivant(_ extra: String...) {
        let app = launch(["-demoEpisode", "-demoCommandes"] + extra)
        let title = app.staticTexts["La traversée"]
        XCTAssertTrue(title.waitForExistence(timeout: 20))
        XCTAssertTrue(button("Lire maintenant", in: app).waitForExistence(timeout: 60), "Rien n'est proposé à la fin")
        photo(extra.isEmpty ? "geste-suite" : "geste-suite-vlc")
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: title)
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 15), .completed, "L'épisode suivant n'est pas parti")
        XCTAssertTrue(app.staticTexts["Retour"].waitForExistence(timeout: 5))
        XCTAssertFalse(button("Épisode suivant", in: app).isEnabled)
        // L'épisode lancé tout seul doit vraiment avancer.
        let position = app.staticTexts["position"]
        let started = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label >= '0:03' AND label < '0:30'"), object: position)
        XCTAssertEqual(XCTWaiter.wait(for: [started], timeout: 20), .completed, "L'épisode suivant ne démarre pas")
    }

    /// Fermé au générique, l'épisode laisse le suivant dans « Reprendre », et la croix le retire.
    func testSuiteDansReprendre() {
        let app = launch("-demoEpisode", "-demoCommandes", "-demoLongue")
        XCTAssertTrue(button("Annuler", in: app).waitForExistence(timeout: 80))
        button("Annuler", in: app).tap()
        button("Fermer", in: app).tap()
        let next = app.buttons.matching(NSPredicate(format: "label CONTAINS 'À suivre · S1 É3'")).firstMatch
        XCTAssertTrue(button("Séries", in: app).waitForExistence(timeout: 20))
        for _ in 0..<6 where !(next.exists && next.isHittable) { app.swipeUp() }
        photo("reprendre-suite")
        XCTAssertTrue(next.isHittable, "L'épisode suivant n'est pas dans Reprendre")
        app.buttons["Retirer Les îles de Reprendre"].firstMatch.tap()
        let confirm = app.buttons["Retirer"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        sleep(1)
        confirm.tap()
        XCTAssertTrue(next.waitForNonExistence(timeout: 5), "La croix ne le retire pas")
    }

    func testAnnulerEpisodeSuivant() {
        let app = launch("-demoEpisode", "-demoCommandes")
        let cancel = button("Annuler", in: app)
        XCTAssertTrue(cancel.waitForExistence(timeout: 80))
        cancel.tap()
        sleep(7)
        XCTAssertTrue(app.staticTexts["La traversée"].exists, "L'épisode suivant est parti quand même")
    }

    func testEpisodesVoisins() {
        let app = launch("-demoEpisode", "-demoCommandes")
        XCTAssertTrue(app.staticTexts["La traversée"].waitForExistence(timeout: 20))
        photo("geste-episode")
        button("Épisode suivant", in: app).tap()
        XCTAssertTrue(app.staticTexts["Retour"].waitForExistence(timeout: 5))
        XCTAssertFalse(button("Épisode suivant", in: app).isEnabled)
        button("Épisode précédent", in: app).tap()
        XCTAssertTrue(app.staticTexts["La traversée"].waitForExistence(timeout: 5))
        button("Épisode précédent", in: app).tap()
        XCTAssertTrue(app.staticTexts["Pilote"].waitForExistence(timeout: 5))
        XCTAssertFalse(button("Épisode précédent", in: app).isEnabled)
    }
}

/// Sortir de l'app pendant une vidéo. L'iPad simulé ouvre la petite fenêtre ; l'iPhone simulé ne la propose pas.
final class FenetreTests: XCTestCase {
    private var app = XCUIApplication()
    private var isPremium = true
    private var windows: Int { UIDevice.current.userInterfaceIdiom == .pad ? 1 : 0 }

    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    private func open(_ arguments: String...) -> XCUIElement {
        app.launchArguments = ["-AppleLanguages", "(fr)", "-AppleLocale", "fr_FR", "-demo", "-essaiFenetre"] + (isPremium ? ["-demoPremium"] : []) + arguments
        app.launch()
        let state = app.staticTexts["fenetre"]
        XCTAssertTrue(state.waitForExistence(timeout: 20))
        return state
    }

    private func expect(_ state: XCUIElement, _ start: String, _ message: String) {
        let done = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label BEGINSWITH %@", start), object: state)
        XCTAssertEqual(XCTWaiter.wait(for: [done], timeout: 40), .completed, "\(message) : \(state.exists ? state.label : "absent")")
    }

    private func photo(_ name: String) {
        let device = UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone"
        let image = XCUIScreen.main.screenshot().image
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let data = UIGraphicsImageRenderer(size: image.size, format: format).jpegData(withCompressionQuality: 0.6) { _ in image.draw(at: .zero) }
        print("CAPTURE:\(device)-fenetre-\(name):\(data.base64EncodedString())")
    }

    /// `engine` joue la vidéo, on sort, on revient.
    private func leaveAndReturn(_ engine: String, _ name: String, away: UInt32 = 6, _ arguments: String...) {
        let state = arguments.count == 1 ? open(arguments[0]) : open(arguments[0], arguments[1])
        expect(state, "\(engine) joue 0", "La vidéo ne démarre pas")
        sleep(4)
        photo("\(name)-avant")
        XCUIDevice.shared.press(.home)
        sleep(away)
        photo(name)
        app.activate()
        // Sans petite fenêtre, un film du lecteur d'Apple se met en pause : normal sur l'iPhone simulé.
        if engine == "VLC" || windows == 1 { expect(state, "\(engine) joue \(windows)", "La vidéo ne suit pas") }
        sleep(2)
        photo("\(name)-retour")
    }

    /// Une chaîne de la TNT : 1440 × 1080 entrelacé, pixels larges, en `.ts`.
    func testDirect() { leaveAndReturn("VLC", "direct", "-demoDirect=http://127.0.0.1:8765/live/tnt.ts") }

    /// Un épisode MKV sous-titré.
    func testMKV() { leaveAndReturn("VLC", "mkv", "-demoEpisode", "-demoSousTitres") }

    func testMP4() { leaveAndReturn("Apple", "mp4", "-demoEpisode") }

    /// L'épisode se termine pendant qu'on est dehors : le suivant doit partir dans la même fenêtre.
    func testEpisodeSuivantDehors() {
        leaveAndReturn("VLC", "suite", away: 45, "-demoEpisode", "-demoSousTitres")
        XCTAssertTrue(app.staticTexts["Retour"].exists || !app.staticTexts["La traversée"].exists, "L'épisode suivant n'est pas parti")
    }

    func testReglageCoupe() {
        let state = open("-demoEpisode", "-demoSousTitres", "-petiteFenetre", "NO")
        expect(state, "VLC joue 0", "La vidéo ne démarre pas")
        XCUIDevice.shared.press(.home)
        sleep(4)
        app.activate()
        expect(state, "VLC joue 0", "La petite fenêtre s'ouvre malgré le réglage")
    }

    /// Version gratuite : pas de fenêtre en sortant, et le bouton du lecteur mène à l'offre.
    func testGratuitSansFenetre() {
        isPremium = false
        let state = open("-demoEpisode", "-demoSousTitres", "-demoCommandes")
        expect(state, "VLC joue 0", "La vidéo ne démarre pas")
        XCUIDevice.shared.press(.home)
        sleep(4)
        app.activate()
        expect(state, "VLC joue 0", "La petite fenêtre s'ouvre sans Premium")
        app.buttons["Image dans l'image"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["La petite fenêtre fait partie de Premium."].waitForExistence(timeout: 20), "L'offre ne s'ouvre pas")
        photo("offre")
    }
}
