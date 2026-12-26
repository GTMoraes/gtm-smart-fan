import Foundation

/// A resposta de um caminho: o retrato, ou por que não deu.
struct Resposta: Sendable {
    enum Fonte: Hashable, Sendable { case iphone, local, casa }
    var fonte: Fonte
    var retrato: Retrato?
    var motivo: String?

    /// Alcançou o ventilador e não há nada a reclamar.
    var boa: Bool { retrato.map { $0.alcanca && $0.erro == nil } ?? false }
}

/// Corta o que passar do prazo: nenhum caminho pode segurar os outros.
func comPrazo(_ segundos: Int, _ fonte: Resposta.Fonte,
              _ pergunta: @escaping @Sendable () async -> Resposta) async -> Resposta {
    await withTaskGroup(of: Resposta.self) { g in
        g.addTask(operation: pergunta)
        g.addTask {
            try? await Task.sleep(for: .seconds(segundos))
            return Resposta(fonte: fonte, motivo: "não respondeu em \(segundos) s")
        }
        let r = await g.next() ?? Resposta(fonte: fonte)
        g.cancelAll()
        return r
    }
}

/// O relógio falando sozinho com o ventilador: na rede local (HTTP) ou pelo
/// Home Assistant. Perto do iPhone, o watchOS passa o tráfego por ele; longe, usa
/// o Wi-Fi do relógio.
struct Rede: Sendable {
    var ajustes: AjustesRemotos

    // MARK: rede local

    /// Sem `velocidade`, só lê o estado.
    func local(_ velocidade: Int? = nil) async -> Resposta {
        var motivos: [String] = []
        for h in ajustes.hosts where !Task.isCancelled {
            let caminho = velocidade.map { "/api/set?speed=\($0)" } ?? "/api/state"
            guard let url = URL(string: "http://\(h)\(caminho)") else { continue }
            var p = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 4)
            p.httpMethod = "GET"
            do {
                let (codigo, j) = try await pedir(p)
                guard codigo == 200, let v = j["speed"] as? Int, let a = j["target"] as? Int else {
                    motivos.append("\(h) respondeu \(codigo)")
                    continue
                }
                return Resposta(fonte: .local, retrato: Retrato(
                    velocidade: min(max(v, 0), 3), alvo: min(max(a, 0), 3),
                    mudando: (j["busy"] as? Int ?? 0) == 1, via: "rede local", feito: velocidade != nil))
            } catch {
                motivos.append("\(h): \(Self.texto(error))")
            }
        }
        return Resposta(fonte: .local, motivo: motivos.isEmpty ? "sem endereço" : motivos.joined(separator: "; "))
    }

    // MARK: Home Assistant

    func casa(_ velocidade: Int? = nil) async -> Resposta {
        func nao(_ m: String) -> Resposta { Resposta(fonte: .casa, motivo: m) }
        guard ajustes.temCasa else { return nao("sem token no iPhone") }
        let entidade = ajustes.entidade.isEmpty ? "fan.ventilador" : ajustes.entidade
        do {
            if let v = velocidade {
                // 33 / 66 / 100: o HA faz teto(pct × 3 / 100). 67 daria 3, não 2.
                let (codigo, _) = v == 0
                    ? try await pedir(casa("POST", "/api/services/fan/turn_off", ["entity_id": entidade]))
                    : try await pedir(casa("POST", "/api/services/fan/set_percentage",
                                           ["entity_id": entidade, "percentage": [0, 33, 66, 100][v]]))
                guard codigo == 200 else { return nao(Self.recusa(codigo)) }
                // o HA responde antes de o ventilador trocar: quem confirma é a leitura seguinte
                return Resposta(fonte: .casa, retrato: Retrato(velocidade: v, alvo: v, mudando: true,
                                                               via: "Home Assistant", feito: true))
            }
            let (codigo, j) = try await pedir(casa("GET", "/api/states/\(entidade)"))
            guard codigo == 200 else { return nao(Self.recusa(codigo)) }
            let estado = j["state"] as? String ?? ""
            if estado != "on", estado != "off" { return nao("o ventilador está fora do ar no HA") }
            let a = j["attributes"] as? [String: Any] ?? [:]
            let pct = (a["percentage"] as? NSNumber)?.doubleValue ?? 0
            // a mesma conta do HA: velocidade = teto(pct × 3 / 100)
            let v = estado == "on" ? min(max(Int((pct * 3 / 100).rounded(.up)), 1), 3) : 0
            return Resposta(fonte: .casa, retrato: Retrato(velocidade: v, alvo: v, via: "Home Assistant"))
        } catch {
            return nao(Self.texto(error))
        }
    }

    private func casa(_ metodo: String, _ caminho: String, _ corpo: [String: Any]? = nil) throws -> URLRequest {
        guard let url = URL(string: ajustes.ha + caminho) else { throw URLError(.badURL) }
        var p = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
        p.httpMethod = metodo
        p.setValue("Bearer \(ajustes.token)", forHTTPHeaderField: "Authorization")
        p.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let corpo { p.httpBody = try JSONSerialization.data(withJSONObject: corpo) }
        return p
    }

    // MARK: comum

    /// (código HTTP, JSON). A resposta dos serviços do HA é uma lista: vira {}.
    private func pedir(_ p: URLRequest) async throws -> (Int, [String: Any]) {
        let (d, r) = try await URLSession.shared.data(for: p)
        let j = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] ?? [:]
        return ((r as? HTTPURLResponse)?.statusCode ?? 0, j)
    }

    private static func recusa(_ codigo: Int) -> String {
        switch codigo {
        case 401: return "o HA recusou o token"
        case 404: return "o HA não conhece o ventilador"
        default:  return "o HA respondeu \(codigo)"
        }
    }

    private static func texto(_ e: Error) -> String {
        switch (e as? URLError)?.code {
        case .timedOut:                              return "sem resposta"
        case .notConnectedToInternet, .networkConnectionLost: return "relógio sem rede"
        case .cannotFindHost, .dnsLookupFailed:      return "nome não encontrado"
        case .cannotConnectToHost:                   return "não conecta"
        case .appTransportSecurityRequiresSecureConnection: return "bloqueado pelo sistema (ATS)"
        case .cancelled:                             return "interrompido"
        default: return "erro \((e as NSError).code)"
        }
    }
}
