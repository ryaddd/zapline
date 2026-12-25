// Dit si cette machine a une vraie carte graphique OpenGL. Sans elle, VLC ne peut pas afficher d'image sur Mac.
import AppKit
let attributes: [NSOpenGLPixelFormatAttribute] = [UInt32(NSOpenGLPFAAccelerated), UInt32(NSOpenGLPFADoubleBuffer), 0]
print("OpenGL accéléré : écran \(CGDisplayUsesOpenGLAcceleration(CGMainDisplayID()) != 0), format \(NSOpenGLPixelFormat(attributes: attributes) != nil)")
