// Passe l'écran de la machine GitHub en 16:9 autour de 1344 points de large : textes lisibles sur la fiche.
import CoreGraphics
let screen = CGMainDisplayID()
let options = [kCGDisplayShowDuplicateLowResolutionModes: kCFBooleanTrue] as CFDictionary
let modes = (CGDisplayCopyAllDisplayModes(screen, options) as? [CGDisplayMode]) ?? []
for mode in modes { print(mode.width, mode.height, mode.pixelWidth, mode.pixelHeight) }
let wide = modes.filter { Double($0.width) / Double($0.height) > 1.55 && (1340...1920).contains($0.width) }
if let best = wide.min(by: { ($0.width, -$0.pixelWidth) < ($1.width, -$1.pixelWidth) }) {
    var configuration: CGDisplayConfigRef?
    CGBeginDisplayConfiguration(&configuration)
    CGConfigureDisplayWithDisplayMode(configuration, screen, best, nil)
    print("Choisi :", best.width, best.height, CGCompleteDisplayConfiguration(configuration, .permanently).rawValue)
}
