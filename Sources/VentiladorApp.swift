import SwiftUI

@main
struct VentiladorApp: App {
    // Antes de qualquer tela: acordado pelo relógio, o app roda sem tela nenhuma.
    init() { PonteRelogio.shared.ligar() }

    var body: some Scene {
        WindowGroup { RaizView() }
    }
}

struct RaizView: View {
    @Environment(\.scenePhase) private var fase

    var body: some View {
        ContentView()
            .safeAreaInset(edge: .top, spacing: 0) { FaixaAtualizacao() }
            // o toque no aviso do Bark abre ventilador://atualizar
            .onOpenURL { url in _ = Atualizacao.shared.abriu(url) }
            .onAppear { ligarAtualizacao() }
            .onChange(of: fase) { _, nova in Atualizacao.shared.faseMudou(nova) }
    }

    private func ligarAtualizacao() {
        Atualizacao.shared.avisar = { FanController.shared.avisoAtualizacao = $0 }
        Atualizacao.shared.ocupado = {
            FanController.shared.wifiScan == .running || FanController.shared.wifiTest == .running
        }
        Task { await Atualizacao.shared.procurar() }
    }
}
