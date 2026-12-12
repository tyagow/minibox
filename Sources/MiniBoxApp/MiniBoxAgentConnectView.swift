import SwiftUI

/// `LauncherHubView` still asks for this name. Connecting agents lives in Settings; delete this with that window.
struct MiniBoxAgentConnectView: View {
    init(openTickerSettings: @escaping () -> Void) {}
    var body: some View { Text("As conexões das IAs ficam em Ajustes, Agentes.").frame(maxWidth: .infinity, maxHeight: .infinity) }
}
