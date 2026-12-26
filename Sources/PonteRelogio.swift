import Combine
import Foundation
import UIKit
import WatchConnectivity

/// O lado do iPhone na conversa com o app do relógio.
///
/// O relógio pede, o iPhone faz pelo caminho que tiver (Bluetooth, rede local ou
/// Home Assistant) e responde com o estado. O pedido acorda este app em segundo
/// plano, então ele não precisa estar aberto. Além disso, o iPhone manda ao relógio
/// os endereços e o token, para ele se virar sem o iPhone (1.2).
@MainActor
final class PonteRelogio: NSObject, ObservableObject {
    static let shared = PonteRelogio()

    enum Situacao { case conferindo, semRelogio, faltaInstalar, instalado }
    @Published private(set) var situacao = Situacao.conferindo
    /// O último pedido do relógio, para conferir em Ajustes se ele está chegando.
    @Published private(set) var ultimoPedido: String?
    @Published private(set) var envio = "ainda não"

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
        mandarAjustes()
    }

    /// Chamado também pelo FanController quando um endereço ou o token muda.
    func mandarAjustes() {
        let s = WCSession.default
        guard WCSession.isSupported(), s.activationState == .activated, s.isPaired, s.isWatchAppInstalled else { return }
        let a = FanController.shared.ajustesParaRelogio
        do {
            try s.updateApplicationContext(a.contexto)
            envio = a.temCasa ? "rede local e Home Assistant" : "só a rede local (falta o token aqui)"
        } catch {
            envio = "não foi (erro \((error as NSError).code))"
        }
    }

    private func atender(_ velocidade: Int?, feitoEm quando: Double?) async -> Retrato {
        // Acordado em segundo plano, o app tem poucos segundos: pede mais ao iOS.
        let tarefa = UIApplication.shared.beginBackgroundTask(withName: "relogio")
        defer { UIApplication.shared.endBackgroundTask(tarefa) }
        let fan = FanController.shared
        let inicio = Date()
        let r: Retrato
        // O relógio desiste em 9 s e tenta outro caminho: atender depois disso
        // poderia desfazer um pedido mais novo.
        if velocidade != nil, let quando, inicio.timeIntervalSince1970 - quando > 9 {
            r = Retrato(erro: "o pedido chegou tarde ao iPhone")
        } else if let velocidade {
            // Acabou de acordar: dá tempo de o Bluetooth conectar antes dos outros caminhos.
            if !fan.temCaminho { await fan.waitForBluetooth(timeout: 1.5) }
            let via = await fan.setSpeedConfirmed(velocidade)
            r = retrato(feito: via != nil)
        } else {
            let alcanca = await fan.conferirAgora()
            var lido = retrato(feito: false)
            if !alcanca { lido.via = "" }
            r = lido
        }
        let quando = Date().formatted(date: .omitted, time: .standard)
        let levou = String(format: "%.1f s", Date().timeIntervalSince(inicio))
        ultimoPedido = "\(quando) · \(r.via.isEmpty ? "sem caminho" : r.via) · \(levou)"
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
        let quando = message[Pedido.quando] as? Double
        Task { @MainActor in
            let r = await self.atender(velocidade, feitoEm: quando)
            replyHandler(r.dicionario)
        }
    }
}
