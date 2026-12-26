import Foundation

/// O que o iPhone manda ao relógio para ele falar com o ventilador sozinho, pelo
/// Wi-Fi ou pela internet. Vai pelo "contexto" do WatchConnectivity: o sistema
/// entrega assim que der e guarda no relógio até vir outro.
struct AjustesRemotos: Equatable, Sendable {
    /// Endereço do Home Assistant, sem barra no fim. Vazio: acesso remoto desligado.
    var ha = ""
    var token = ""
    var entidade = ""
    /// Endereços do ventilador na rede local, na ordem de tentar.
    var hosts: [String] = []

    var temCasa: Bool { !ha.isEmpty && !token.isEmpty }
}

extension AjustesRemotos {
    var contexto: [String: Any] { ["ha": ha, "tok": token, "ent": entidade, "hosts": hosts] }

    init?(contexto c: [String: Any]) {
        guard let hosts = c["hosts"] as? [String] else { return nil }
        self.init(ha: c["ha"] as? String ?? "", token: c["tok"] as? String ?? "",
                  entidade: c["ent"] as? String ?? "", hosts: hosts)
    }
}
