import SwiftUI

@main
struct RelogioApp: App {
    init() { Controle.shared.ligar() }

    var body: some Scene {
        WindowGroup { TelaVentilador() }
    }
}

struct TelaVentilador: View {
    @ObservedObject private var c = Controle.shared
    @Environment(\.scenePhase) private var fase

    private let nomes = ["Desligado", "Lento", "Médio", "Rápido"]
    private let azul  = Color(red: 0.37, green: 0.69, blue: 0.94)

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                VStack(spacing: 1) {
                    Text(titulo).font(.system(.title3, design: .rounded).weight(.bold))
                    Text(legenda).font(.caption2).foregroundStyle(.secondary)
                }
                LazyVGrid(columns: [GridItem(spacing: 8), GridItem()], spacing: 8) {
                    ForEach(0..<4, id: \.self) { botao($0) }
                }
                if let e = c.erro {
                    Text(e).font(.caption2).foregroundStyle(.orange)
                        .multilineTextAlignment(.center)
                }
                if !c.detalhes.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(c.detalhes, id: \.self) { Text($0) }
                    }
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                }
                Text("build \(BuildInfo.run) · \(BuildInfo.commit)")
                    .font(.system(size: 10).monospaced())
                    .foregroundStyle(.tertiary)
                    .padding(.top, 2)
            }
            .padding(.horizontal, 4)
        }
        .onChange(of: fase, initial: true) { _, nova in
            switch nova {
            case .active:     c.apareceu()
            case .inactive:   c.pausou()
            case .background: c.saiu()
            @unknown default: break
            }
        }
    }

    private func botao(_ n: Int) -> some View {
        let marcado = conhecido && (c.enviando ?? c.retrato.alvo) == n
        return Button { c.mudar(n) } label: {
            VStack(spacing: 2) {
                if c.enviando == n {
                    ProgressView().frame(height: 26)
                } else if n == 0 {
                    Image(systemName: "power").font(.system(size: 20, weight: .semibold)).frame(height: 26)
                } else {
                    Text("\(n)").font(.system(size: 24, weight: .bold, design: .rounded)).frame(height: 26)
                }
                Text(n == 0 ? "Desligar" : nomes[n]).font(.caption2).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9)
            .background(marcado ? azul.opacity(0.32) : Color.white.opacity(0.12),
                        in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(marcado ? azul : .clear, lineWidth: 1.5))
        }
        .buttonStyle(.plain)
        .disabled(c.enviando != nil)
        .accessibilityLabel(n == 0 ? "Desligar" : "Velocidade \(n), \(nomes[n])")
    }

    /// Antes da primeira resposta não há velocidade para mostrar.
    private var conhecido: Bool {
        if c.enviando != nil { return true }
        switch c.caminho {
        case .iphone, .rede, .direto: return true
        case .procurando, .chamando, .nenhum: return false
        }
    }

    private var titulo: String {
        conhecido && c.enviando == nil ? nomes[c.retrato.velocidade] : "Ventilador"
    }

    private var legenda: String {
        if let n = c.enviando { return n == 0 ? "desligando…" : "mudando para \(nomes[n].lowercased())…" }
        if conhecido, c.retrato.mudando || c.retrato.velocidade != c.retrato.alvo {
            return "mudando para \(nomes[c.retrato.alvo].lowercased())…"
        }
        switch c.caminho {
        case .procurando:      return "procurando por Bluetooth…"
        case .chamando:        return "chamando o iPhone…"
        case .direto:          return "direto, por Bluetooth"
        case .iphone(let via): return "pelo iPhone · \(via)"
        case .rede(let via):   return "sem o iPhone · \(via)"
        case .nenhum:          return "sem conexão"
        }
    }
}
