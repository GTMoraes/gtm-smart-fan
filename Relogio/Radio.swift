import CoreBluetooth
import Foundation

/// Bluetooth direto do relógio com o ventilador: o primeiro caminho, sempre.
///
/// O ventilador aceita uma conexão e some da busca enquanto ela dura: se o iPhone
/// está ligado nele, o relógio não o acha, e o caminho é o iPhone. Pelo mesmo
/// motivo, o relógio solta o ventilador ao sair da tela.
@MainActor
final class Radio: NSObject {
    var recebeu: (Retrato) -> Void = { _ in }
    var caiu: () -> Void = {}
    /// Por que não dá para procurar (Bluetooth desligado, sem permissão).
    private(set) var impedimento: String?
    /// Desde quando está procurando sem achar.
    private(set) var procurandoDesde: Date?

    // Os mesmos do firmware e do FanController.swift (o workflow confere).
    private let servicoUUID = CBUUID(string: "6F7A0001-4B2E-4A6D-9C1F-2B5D7E8A3C10")
    private let comandoUUID = CBUUID(string: "6F7A0002-4B2E-4A6D-9C1F-2B5D7E8A3C10")
    private let estadoUUID  = CBUUID(string: "6F7A0003-4B2E-4A6D-9C1F-2B5D7E8A3C10")

    private var central: CBCentralManager?
    private var ventilador: CBPeripheral?
    private var comando: CBCharacteristic?
    private var conectandoDesde: Date?
    private var escrita: CheckedContinuation<Bool, Never>?
    private var escritaNumero = 0

    var ligado: Bool { ventilador?.state == .connected && comando != nil }

    /// Pode ser chamado quantas vezes for: só começa o que ainda não começou.
    func procurar() {
        if procurandoDesde == nil { procurandoDesde = Date() }
        guard let central else {
            central = CBCentralManager(delegate: self, queue: .main)      // aqui o relógio pede a permissão
            return
        }
        guard central.state == .poweredOn, !ligado else { return }
        if let v = ventilador {
            // caiu sem avisar, ou a conexão não anda: começa de novo
            let demorou = Date().timeIntervalSince(conectandoDesde ?? .distantPast) > 8
            guard v.state == .disconnected || demorou else { return }
            central.cancelPeripheralConnection(v)
            esquecer()
        }
        if !central.isScanning { central.scanForPeripherals(withServices: [servicoUUID]) }
    }

    /// Para tudo e devolve o ventilador, para o iPhone poder conectar.
    func soltar() {
        procurandoDesde = nil
        central?.stopScan()
        if let v = ventilador { central?.cancelPeripheralConnection(v) }
        esquecer()
    }

    /// Pulso abaixado: para a busca, mas não larga o ventilador se já o tem.
    func descansar() {
        guard ventilador == nil else { return }
        central?.stopScan()
        procurandoDesde = nil
    }

    /// Dá ao Bluetooth a preferência: espera até 2 s do começo da busca para o
    /// ventilador aparecer e, se apareceu, mais 4 s para conectar.
    func prioridade() async -> Bool {
        while !ligado, impedimento == nil, ventilador == nil,
              Date().timeIntervalSince(procurandoDesde ?? .distantPast) < 2 {
            try? await Task.sleep(for: .milliseconds(100))
            if Task.isCancelled { return ligado }
        }
        if ligado { return true }
        return ventilador != nil ? await esperar(segundos: 4) : false
    }

    func esperar(segundos: Double) async -> Bool {
        let fim = Date().addingTimeInterval(segundos)
        while Date() < fim, impedimento == nil {
            if ligado { return true }
            try? await Task.sleep(for: .milliseconds(200))
        }
        return ligado
    }

    /// Manda a velocidade e espera o ventilador confirmar que recebeu.
    func mandar(_ velocidade: Int) async -> Bool {
        guard ligado, let v = ventilador, let c = comando, escrita == nil else { return false }
        escritaNumero += 1
        let numero = escritaNumero
        return await withCheckedContinuation { k in
            escrita = k
            v.writeValue(Data([0x01, UInt8(velocidade)]), for: c, type: .withResponse)
            Task {
                try? await Task.sleep(for: .seconds(4))
                if numero == self.escritaNumero { self.terminarEscrita(false) }
            }
        }
    }

    private func terminarEscrita(_ ok: Bool) {
        let k = escrita
        escrita = nil
        k?.resume(returning: ok)
    }

    private func esquecer() {
        ventilador?.delegate = nil
        ventilador = nil
        comando = nil
        conectandoDesde = nil
        terminarEscrita(false)
    }
}

// A central foi criada com a fila principal: tudo aqui chega nela.
extension Radio: CBCentralManagerDelegate, CBPeripheralDelegate {
    func centralManagerDidUpdateState(_ c: CBCentralManager) {
        switch c.state {
        case .poweredOn:    impedimento = nil
        case .poweredOff:   impedimento = "O Bluetooth do relógio está desligado."
        case .unauthorized: impedimento = "Libere o Bluetooth para o Ventilador nos Ajustes do relógio."
        case .unsupported:  impedimento = "Este relógio não tem o Bluetooth necessário."
        default: break
        }
        if c.state == .poweredOn, procurandoDesde != nil { procurar() }
    }

    func centralManager(_ c: CBCentralManager, didDiscover p: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard ventilador == nil else { return }
        c.stopScan()
        ventilador = p
        conectandoDesde = Date()
        p.delegate = self
        c.connect(p)
    }

    func centralManager(_ c: CBCentralManager, didConnect p: CBPeripheral) {
        p.discoverServices([servicoUUID])
    }

    func centralManager(_ c: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
        perdeu(p)
    }

    func centralManager(_ c: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        perdeu(p)
    }

    private func perdeu(_ p: CBPeripheral) {
        guard p == ventilador else { return }          // o que já foi solto
        esquecer()
        caiu()
        if procurandoDesde != nil { procurandoDesde = Date(); procurar() }
    }

    func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        for s in p.services ?? [] where s.uuid == servicoUUID {
            p.discoverCharacteristics([comandoUUID, estadoUUID], for: s)
        }
    }

    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor s: CBService, error: Error?) {
        for ch in s.characteristics ?? [] {
            if ch.uuid == comandoUUID { comando = ch }
            if ch.uuid == estadoUUID {
                p.setNotifyValue(true, for: ch)
                p.readValue(for: ch)
            }
        }
    }

    func peripheral(_ p: CBPeripheral, didUpdateValueFor ch: CBCharacteristic, error: Error?) {
        guard ch.uuid == estadoUUID, let d = ch.value, let r = Retrato(pacote: d) else { return }
        recebeu(r)
    }

    func peripheral(_ p: CBPeripheral, didWriteValueFor ch: CBCharacteristic, error: Error?) {
        if ch.uuid == comandoUUID { terminarEscrita(error == nil) }
    }
}
