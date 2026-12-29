// Passe l'écran de la machine GitHub à sa plus grande taille 16:10 ou 16:9, pour de belles captures.
import CoreGraphics
let screen = CGMainDisplayID()
let options = [kCGDisplayShowDuplicateLowResolutionModes: kCFBooleanTrue] as CFDictionary
let modes = (CGDisplayCopyAllDisplayModes(screen, options) as? [CGDisplayMode]) ?? []
for mode in modes { print(mode.width, mode.height, mode.pixelWidth, mode.pixelHeight) }
let wide = modes.filter { Double($0.width) / Double($0.height) > 1.55 && (1280...1920).contains($0.width) }
if let best = wide.max(by: { ($0.pixelWidth, $0.width) < ($1.pixelWidth, $1.width) }) {
    var configuration: CGDisplayConfigRef?
    CGBeginDisplayConfiguration(&configuration)
    CGConfigureDisplayWithDisplayMode(configuration, screen, best, nil)
    print("Choisi :", best.width, best.height, CGCompleteDisplayConfiguration(configuration, .permanently).rawValue)
}
