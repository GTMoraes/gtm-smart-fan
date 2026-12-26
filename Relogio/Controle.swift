import Combine
import Foundation
import WatchConnectivity
import WatchKit

/// O estado do app do relógio e a escolha do caminho até o ventilador:
///
/// 1. Bluetooth direto: funciona com o iPhone longe.
/// 2. O iPhone, que está sempre com alguma conexão (Wi-Fi ou 5G).
/// 3. A rede do próprio relógio, só se o iPhone não atender.
@MainActor
final class Controle: NSObject, ObservableObject {
    static let shared = Controle()

    enum Caminho: Equatable {
        case procurando           // por Bluetooth
        case chamando             // esperando o iPhone (acordar o app dele leva alguns segundos)
        case direto               // Bluetooth do relógio
        case iphone(String)       // por onde o iPhone fala com o ventilador
        case rede(String)         // a rede do relógio: rede local ou Home Assistant
        case nenhum
    }

    @Published private(set) var retrato = Retrato()
    @Published private(set) var caminho = Caminho.procurando
    /// A velocidade pedida, enquanto espera a resposta.
    @Published private(set) var enviando: Int?
    @Published private(set) var erro: String?
    /// Sem conexão: o que cada caminho respondeu, uma linha por caminho.
    @Published private(set) var detalhes: [String] = []

    private let radio = Radio()
    private var ciclo: Task<Void, Never>?
    private var sessao: WCSession { WCSession.default }
    private var motivos: [Resposta.Fonte: String] = [:]
    /// Velocidade pedida e ainda não vista numa leitura. Até vencer, uma leitura
    /// velha (o HA demora ~1 s) não desfaz o pedido na tela.
    private var pedido: (velocidade: Int, ate: Date)?

    override init() {
        super.init()
        radio.recebeu = { [weak self] r in
            guard let self else { return }
            self.pedido = nil
            self.retrato = r
            self.caminho = .direto
            self.detalhes = []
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

    /// Os ajustes que o iPhone mandou; o sistema guarda o último. nil = nunca chegaram.
    private var rede: Rede? {
        AjustesRemotos(contexto: sessao.receivedApplicationContext).map(Rede.init(ajustes:))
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
        radio.descansar()
    }

    func saiu() {
        pausou()
        radio.soltar()
        erro = nil
        detalhes = []
        if caminho != .procurando { caminho = .procurando }
    }

    // MARK: estado

    private func conferir() async {
        // Por Bluetooth, o ventilador avisa sozinho a cada mudança e a cada 2 s.
        guard !radio.ligado, enviando == nil else { return }
        // A busca fica ligada enquanto o app está na tela: chegou perto, conecta.
        radio.procurar()
        if await radio.prioridade() { return }
        await sessaoPronta()
        guard !radio.ligado, enviando == nil, !Task.isCancelled else { return }
        if caminho == .procurando || caminho == .nenhum, sessao.isReachable { caminho = .chamando }
        let r = await pelaRede()
        guard !radio.ligado, enviando == nil, !Task.isCancelled else { return }
        if let r {
            aplicar(r)
        } else {
            caminho = .nenhum
            erro = "Não alcancei o ventilador."
            detalhes = explicar()
        }
    }

    /// O iPhone primeiro. A rede do relógio só entra se ele estiver fora de
    /// alcance, ou se não responder em 7 s.
    private func pelaRede() async -> Resposta? {
        motivos = [:]
        let rede = rede
        let espera = sessao.isReachable ? 7 : 0
        return await withTaskGroup(of: Resposta.self) { g in
            g.addTask { await comPrazo(12, .iphone) { await self.peloIphone() } }
            if let rede {
                g.addTask {
                    try? await Task.sleep(for: .seconds(espera))
                    return await comPrazo(6, .local) { await rede.local() }
                }
                g.addTask {
                    try? await Task.sleep(for: .seconds(espera))
                    return await comPrazo(8, .casa) { await rede.casa() }
                }
            }
            for await r in g {
                if r.boa { g.cancelAll(); return r }
                self.motivos[r.fonte] = r.motivo ?? r.retrato?.erro ?? "não alcança o ventilador"
            }
            return nil
        }
    }

    private func aplicar(_ resposta: Resposta) {
        guard var r = resposta.retrato else { return }
        caminho = resposta.fonte == .iphone ? .iphone(r.via) : .rede(r.via)
        erro = nil
        detalhes = []
        if let p = pedido {
            if r.velocidade == p.velocidade, r.alvo == p.velocidade, !r.mudando {
                pedido = nil                                  // confirmado
            } else if r.alvo != p.velocidade {
                if Date() < p.ate {
                    r.alvo = p.velocidade
                    r.mudando = true
                } else {
                    pedido = nil
                    erro = "O ventilador não confirmou a velocidade \(p.velocidade)."
                }
            }
        }
        retrato = r
    }

    private func explicar() -> [String] {
        var l = ["Bluetooth: " + (radio.impedimento ?? "não achei o ventilador por perto"),
                 "iPhone: " + (motivos[.iphone] ?? "não respondeu")]
        if rede == nil {
            l.append("Rede do relógio: os ajustes não chegaram do iPhone. Abra o Ventilador nele.")
        } else {
            l.append("Rede local: " + (motivos[.local] ?? "não respondeu"))
            l.append("Home Assistant: " + (motivos[.casa] ?? "não respondeu"))
        }
        return l
    }

    // MARK: comando

    func mudar(_ velocidade: Int) {
        guard enviando == nil else { return }
        enviando = velocidade
        erro = nil
        detalhes = []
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
        radio.procurar()
        if await radio.prioridade(), await radio.mandar(velocidade) { return true }
        await sessaoPronta()
        motivos = [:]
        let rede = rede
        // Um de cada vez: dois caminhos ao mesmo tempo poderiam entregar fora de ordem.
        for fonte in [Resposta.Fonte.iphone, .local, .casa] {
            let r: Resposta
            switch fonte {
            case .iphone: r = await comPrazo(9, .iphone) { await self.peloIphone(velocidade) }
            case .local:  guard let rede else { continue }; r = await comPrazo(6, .local) { await rede.local(velocidade) }
            case .casa:   guard let rede else { continue }; r = await comPrazo(8, .casa) { await rede.casa(velocidade) }
            }
            if let t = r.retrato, t.feito {
                pedido = (velocidade, Date().addingTimeInterval(8))
                aplicar(Resposta(fonte: fonte, retrato: t))
                return true
            }
            motivos[fonte] = r.motivo ?? r.retrato?.erro ?? "não alcança o ventilador"
            // enquanto isso, o Bluetooth pode ter conectado
            if radio.ligado, await radio.mandar(velocidade) { return true }
        }
        caminho = .nenhum
        erro = "O ventilador não respondeu."
        detalhes = explicar()
        return false
    }

    // MARK: iPhone

    /// Pede ao app do iPhone (acorda ele, se preciso). Sem `velocidade`, só o estado.
    private func peloIphone(_ velocidade: Int? = nil) async -> Resposta {
        guard sessao.activationState == .activated else { return Resposta(fonte: .iphone, motivo: "sessão não abriu") }
        guard sessao.isReachable else { return Resposta(fonte: .iphone, motivo: "fora de alcance") }
        var mensagem: [String: Any] = [Pedido.quando: Date().timeIntervalSince1970]
        mensagem[velocidade == nil ? Pedido.estado : Pedido.velocidade] = velocidade ?? 1
        let resposta = UmaVez()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { k in
                resposta.guardar(k)
                Self.enviar(mensagem, resposta)
            }
        } onCancel: {
            resposta.entregar(Resposta(fonte: .iphone, motivo: "interrompido"))
        }
    }

    // Fora da thread principal: é onde o WatchConnectivity chama as respostas.
    nonisolated private static func enviar(_ mensagem: [String: Any], _ resposta: UmaVez) {
        WCSession.default.sendMessage(mensagem, replyHandler: { d in
            let r = Retrato(dicionario: d)
            resposta.entregar(Resposta(fonte: .iphone, retrato: r, motivo: r == nil ? "resposta estranha" : r?.erro))
        }, errorHandler: { e in
            resposta.entregar(Resposta(fonte: .iphone, motivo: "não atendeu (erro \((e as NSError).code))"))
        })
        DispatchQueue.global().asyncAfter(deadline: .now() + 12) {
            resposta.entregar(Resposta(fonte: .iphone, motivo: "não respondeu em 12 s"))
        }
    }

    /// Logo que o app abre, a sessão com o iPhone ainda está subindo.
    private func sessaoPronta() async {
        for _ in 0..<10 where sessao.activationState != .activated {
            try? await Task.sleep(for: .milliseconds(200))
        }
    }
}

/// Entrega só a primeira resposta: a do iPhone, o erro, o fim do prazo ou a desistência.
private final class UmaVez: @unchecked Sendable {
    private let trava = NSLock()
    private var k: CheckedContinuation<Resposta, Never>?
    private var adiantada: Resposta?
    private var acabou = false

    func guardar(_ k: CheckedContinuation<Resposta, Never>) {
        trava.lock()
        if let r = adiantada {               // desistiram antes de começar
            trava.unlock()
            k.resume(returning: r)
            return
        }
        self.k = k
        trava.unlock()
    }

    func entregar(_ r: Resposta) {
        trava.lock()
        guard !acabou else { trava.unlock(); return }
        acabou = true
        let quem = k
        k = nil
        if quem == nil { adiantada = r }
        trava.unlock()
        quem?.resume(returning: r)
    }
}

extension Controle: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState,
                             error: Error?) {}
}
