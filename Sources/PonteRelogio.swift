import Combine
import Foundation
import WatchConnectivity

/// O lado do iPhone na conversa com o app do relógio.
///
/// O relógio pede, o iPhone faz pelo caminho que tiver (Bluetooth, rede local ou
/// Home Assistant) e responde com o estado. O pedido acorda este app em segundo
/// plano, então ele não precisa estar aberto.
@MainActor
final class PonteRelogio: NSObject, ObservableObject {
    static let shared = PonteRelogio()

    enum Situacao { case conferindo, semRelogio, faltaInstalar, instalado }
    @Published private(set) var situacao = Situacao.conferindo

    /// Chamado ao abrir o app, antes de qualquer tela: acordado pelo relógio, o
    /// app roda sem tela nenhuma.
    func ligar() {
        guard WCSession.isSupported() else { situacao = .semRelogio; return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    private func conferir() {
        let s = WCSession.default
        guard s.activationState == .activated else { situacao = .conferindo; return }
        situacao = !s.isPaired ? .semRelogio : (s.isWatchAppInstalled ? .instalado : .faltaInstalar)
    }

    private func atender(_ velocidade: Int?) async -> Retrato {
        let fan = FanController.shared
        // Acabou de acordar: dá tempo de o Bluetooth conectar antes dos outros caminhos.
        if !fan.temCaminho { await fan.waitForBluetooth(timeout: 3) }
        if let velocidade {
            let via = await fan.setSpeedConfirmed(velocidade)
            return retrato(feito: via != nil)
        }
        let alcanca = await fan.conferirAgora()
        var r = retrato(feito: false)
        if !alcanca { r.via = "" }
        return r
    }

    private func retrato(feito: Bool) -> Retrato {
        let fan = FanController.shared
        var r = Retrato(velocidade: fan.state.speed, alvo: fan.state.target, mudando: fan.state.busy,
                        feito: feito, erro: fan.lastError)
        switch fan.link {
        case .bluetooth: r.via = "Bluetooth"
        case .wifi:      r.via = "rede local"
        case .remote:    r.via = "Home Assistant"
        default:         r.via = ""
        }
        return r
    }
}

// Estes avisos chegam fora da thread principal.
extension PonteRelogio: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState,
                             error: Error?) {
        Task { @MainActor in self.conferir() }
    }

    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor in self.conferir() }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

    /// Trocou de relógio: liga a sessão do novo.
    nonisolated func sessionDidDeactivate(_ session: WCSession) { session.activate() }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any],
                             replyHandler: @escaping ([String: Any]) -> Void) {
        let velocidade = message[Pedido.velocidade] as? Int
        Task { @MainActor in
            let r = await self.atender(velocidade)
            replyHandler(r.dicionario)
        }
    }
}
