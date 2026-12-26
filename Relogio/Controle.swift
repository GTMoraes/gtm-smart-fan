import Combine
import Foundation
import WatchConnectivity
import WatchKit

/// O estado do app do relógio e a escolha do caminho: pelo iPhone, se ele
/// estiver por perto; se não, direto com o ventilador por Bluetooth.
@MainActor
final class Controle: NSObject, ObservableObject {
    static let shared = Controle()

    enum Caminho: Equatable {
        case procurando
        case iphone(String)
        case direto
        case nenhum
    }

    @Published private(set) var retrato = Retrato()
    @Published private(set) var caminho = Caminho.procurando
    /// A velocidade pedida, enquanto espera a resposta.
    @Published private(set) var enviando: Int?
    @Published private(set) var erro: String?

    private let radio = Radio()
    private var ciclo: Task<Void, Never>?
    private var sessao: WCSession { WCSession.default }

    override init() {
        super.init()
        radio.recebeu = { [weak self] r in
            guard let self else { return }
            self.retrato = r
            self.caminho = .direto
            if self.enviando == nil { self.erro = nil }
        }
        radio.caiu = { [weak self] in
            if self?.caminho == .direto { self?.caminho = .procurando }
        }
    }

    func ligar() {
        sessao.delegate = self
        sessao.activate()
    }

    // MARK: tela

    func apareceu() {
        ciclo?.cancel()
        ciclo = Task { [weak self] in
            while !Task.isCancelled {
                await self?.conferir()
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    /// Pulso abaixado: para de perguntar, mas não larga o ventilador.
    func pausou() {
        ciclo?.cancel()
        ciclo = nil
    }

    func saiu() {
        pausou()
        radio.soltar()
        erro = nil
        if caminho != .procurando { caminho = .procurando }
    }

    // MARK: estado

    private func conferir() async {
        // Direto, o ventilador avisa sozinho a cada mudança e a cada 2 s.
        guard !radio.ligado, enviando == nil else { return }
        // logo que o app abre, a sessão ainda está subindo
        for _ in 0..<10 where sessao.activationState != .activated {
            try? await Task.sleep(for: .milliseconds(200))
        }
        if sessao.isReachable {
            // O iPhone demora se precisar acordar o app; enquanto isso, tenta direto.
            let demora = Task { [radio] in
                try? await Task.sleep(for: .seconds(5))
                if !Task.isCancelled { radio.procurar() }
            }
            let r = await perguntar([Pedido.estado: 1])
            demora.cancel()
            guard !radio.ligado, enviando == nil, !Task.isCancelled else { return }
            if let r, r.alcanca {
                retrato = r
                caminho = .iphone(r.via)
                erro = r.erro
                if r.erro == nil { radio.soltar() } else { radio.procurar() }
                return
            }
        }
        guard !Task.isCancelled else { return }
        radio.procurar()
        if let motivo = radio.impedimento {
            caminho = .nenhum
            erro = motivo
        } else if Date().timeIntervalSince(radio.procurandoDesde ?? Date()) > 10 {
            caminho = .nenhum
            erro = sessao.isReachable ? "Nem o iPhone nem o relógio acham o ventilador."
                                      : "Não achei o ventilador. Chegue mais perto dele ou do iPhone."
        } else {
            caminho = .procurando
        }
    }

    // MARK: comando

    func mudar(_ velocidade: Int) {
        guard enviando == nil else { return }
        enviando = velocidade
        erro = nil
        Task {
            let ok = await mandar(velocidade)
            enviando = nil
            WKInterfaceDevice.current().play(ok ? .success : .failure)
            if ok, !radio.ligado {
                try? await Task.sleep(for: .seconds(1))       // o ventilador leva ~0,5 s para trocar
                await conferir()
            }
        }
    }

    private func mandar(_ velocidade: Int) async -> Bool {
        if radio.ligado, await radio.mandar(velocidade) { return true }
        var motivo: String?
        if sessao.isReachable, let r = await perguntar([Pedido.velocidade: velocidade]) {
            if r.feito {
                retrato = r
                caminho = .iphone(r.via)
                return true
            }
            motivo = r.erro
        }
        radio.procurar()
        if await radio.esperar(segundos: 8), await radio.mandar(velocidade) { return true }
        erro = radio.impedimento ?? motivo ?? "O ventilador não respondeu. Tente de novo."
        return false
    }

    // MARK: iPhone

    /// Pergunta ao app do iPhone (acorda ele, se preciso). nil = não respondeu.
    private func perguntar(_ mensagem: [String: Any]) async -> Retrato? {
        await withCheckedContinuation { k in
            Self.enviar(mensagem, UmaVez(k))
        }
    }

    // Fora da thread principal: é onde o WatchConnectivity chama as respostas.
    nonisolated private static func enviar(_ mensagem: [String: Any], _ resposta: UmaVez) {
        WCSession.default.sendMessage(mensagem,
                                      replyHandler: { resposta.entregar(Retrato(dicionario: $0)) },
                                      errorHandler: { _ in resposta.entregar(nil) })
        DispatchQueue.global().asyncAfter(deadline: .now() + 15) { resposta.entregar(nil) }
    }
}

/// Entrega só a primeira resposta: a do iPhone, o erro ou o fim do prazo.
private final class UmaVez: @unchecked Sendable {
    private let trava = NSLock()
    private var k: CheckedContinuation<Retrato?, Never>?

    init(_ k: CheckedContinuation<Retrato?, Never>) { self.k = k }

    func entregar(_ r: Retrato?) {
        trava.lock()
        let quem = k
        k = nil
        trava.unlock()
        quem?.resume(returning: r)
    }
}

extension Controle: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState,
                             error: Error?) {}
}
