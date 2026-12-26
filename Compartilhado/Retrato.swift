import Foundation

/// O que o relógio precisa saber do ventilador. Vem do iPhone (WatchConnectivity,
/// como dicionário) ou direto do pacote de estado do Bluetooth.
struct Retrato: Equatable, Sendable {
    var velocidade = 0
    var alvo = 0
    var mudando = false
    /// Por onde quem mandou o retrato fala com o ventilador. Vazio: não alcança.
    var via = ""
    /// Resposta a um pedido de velocidade: algum caminho aceitou.
    var feito = false
    var erro: String?

    var alcanca: Bool { !via.isEmpty }
}

/// As chaves das mensagens do relógio para o iPhone.
enum Pedido {
    static let velocidade = "velocidade"      // 0...3
    static let estado = "estado"
    /// Hora do pedido: um atrasado não pode desfazer um mais novo.
    static let quando = "quando"
}

extension Retrato {
    var dicionario: [String: Any] {
        var d: [String: Any] = ["v": velocidade, "a": alvo, "m": mudando, "via": via, "ok": feito]
        if let erro { d["erro"] = erro }
        return d
    }

    init?(dicionario d: [String: Any]) {
        guard let v = d["v"] as? Int, let a = d["a"] as? Int else { return nil }
        self.init(velocidade: min(max(v, 0), 3), alvo: min(max(a, 0), 3),
                  mudando: d["m"] as? Bool ?? false, via: d["via"] as? String ?? "",
                  feito: d["ok"] as? Bool ?? false, erro: d["erro"] as? String)
    }

    /// Pacote de estado do firmware (PROTOCOLO.md): [velocidade, alvo, mudando, ...].
    init?(pacote d: Data) {
        let b = [UInt8](d)
        guard b.count >= 7 else { return nil }
        self.init(velocidade: min(Int(b[0]), 3), alvo: min(Int(b[1]), 3), mudando: b[2] == 1)
    }
}
