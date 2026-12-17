import UIKit
import Network
import CoreBluetooth
import Observation
import POSCore

/// Routes receipts to AirPrint, raw-TCP ESC/POS (port 9100), or Bluetooth LE ESC/POS printers.
@MainActor
@Observable
final class PrintService {
    static let shared = PrintService()
    let bluetooth = BluetoothPrinterManager()
    let discovery = NetworkPrinterDiscovery()

    /// Prints a receipt to the given printer. Thermal printers receive ESC/POS bytes; AirPrint receives a PDF.
    func print(_ receipt: Receipt, to printer: PrinterConfig, logo: UIImage? = nil, kickDrawer: Bool = false) async throws {
        switch printer.connection {
        case .airPrint:
            let pdf = ReceiptPDF.render(receipt, paper: printer.paperWidth, logo: logo)
            try await airPrint(pdf, jobName: "Toast Test #\(receipt.orderNumber)", printerURL: printer.airPrintURL, paper: printer.paperWidth)
        case .network:
            let bytes = ESCPOSEncoder.encode(receipt, columns: printer.paperWidth.columns, kickDrawer: kickDrawer)
            try await NetworkPrinterClient.send(Data(bytes), to: printer)
        case .bluetooth:
            let bytes = ESCPOSEncoder.encode(receipt, columns: printer.paperWidth.columns, kickDrawer: kickDrawer)
            guard let id = printer.bluetoothId.flatMap(UUID.init(uuidString:)) else { throw PrintError.notConnected }
            try await bluetooth.write(Data(bytes), to: id)
        }
    }

    func testPrint(_ printer: PrinterConfig) async throws {
        let receipt = Receipt(lines: [.banner("TOAST TEST PRINTER CHECK"), .title("Test Print"), .pair("Printer", printer.name),
                                      .pair("Connection", printer.connection.label), .pair("Paper", printer.paperWidth.label),
                                      .divider, .text(String(repeating: "1234567890", count: 7)),
                                      .centered("If this line is centered, the"), .centered("paper width is set correctly."), .blank],
                              orderNumber: 0)
        try await print(receipt, to: printer)
    }

    /// Opens a connection without printing (connection test).
    func testConnection(_ printer: PrinterConfig) async throws -> String {
        switch printer.connection {
        case .network:
            try await NetworkPrinterClient.send(Data(ESCPOSEncoder.initialize), to: printer)
            return "Connected to \(printer.host.isEmpty ? (printer.bonjourName ?? "printer") : printer.host)."
        case .bluetooth:
            guard let id = printer.bluetoothId.flatMap(UUID.init(uuidString:)) else { throw PrintError.notConnected }
            try await bluetooth.write(Data(ESCPOSEncoder.initialize), to: id)
            return "Bluetooth printer connected and writable."
        case .airPrint:
            guard let s = printer.airPrintURL, let url = URL(string: s) else { return "AirPrint will ask for a printer each time." }
            let ok = await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
                UIPrinter(url: url).contactPrinter { c.resume(returning: $0) }
            }
            if !ok { throw PrintError.connectionFailed("AirPrint printer unreachable") }
            return "AirPrint printer is reachable."
        }
    }

    func airPrint(_ pdf: Data, jobName: String, printerURL: String?, paper: PaperWidth) async throws {
        let controller = UIPrintInteractionController.shared
        let info = UIPrintInfo(dictionary: nil)
        info.outputType = .grayscale
        info.jobName = jobName
        controller.printInfo = info
        controller.printingItem = pdf
        let completed: Bool = try await withCheckedThrowingContinuation { cont in
            let handler: UIPrintInteractionController.CompletionHandler = { _, completed, error in
                if let error { cont.resume(throwing: error) } else { cont.resume(returning: completed) }
            }
            if let s = printerURL, let url = URL(string: s) {
                _ = controller.print(to: UIPrinter(url: url), completionHandler: handler)
            } else {
                _ = controller.present(animated: true, completionHandler: handler)
            }
        }
        if !completed { throw PrintError.cancelled }
    }

    /// Presents the system AirPrint printer picker; returns the chosen printer URL.
    func pickAirPrintPrinter() async -> (name: String, url: String)? {
        await withCheckedContinuation { cont in
            let picker = UIPrinterPickerController(initiallySelectedPrinter: nil)
            _ = picker.present(animated: true) { p, selected, _ in
                if selected, let printer = p.selectedPrinter {
                    cont.resume(returning: (printer.displayName, printer.url.absoluteString))
                } else {
                    cont.resume(returning: nil)
                }
            }
        }
    }
}

/// Raw TCP printing (JetDirect / port 9100), the protocol used by Epson TM, Star (ESC/POS mode), and most LAN thermal printers.
enum NetworkPrinterClient {
    static func endpoint(for p: PrinterConfig) -> NWEndpoint? {
        if !p.host.isEmpty, let port = NWEndpoint.Port(rawValue: UInt16(clamping: p.port)) {
            return .hostPort(host: NWEndpoint.Host(p.host), port: port)
        }
        if let name = p.bonjourName, let type = p.bonjourType { return .service(name: name, type: type, domain: "local.", interface: nil) }
        return nil
    }

    static func send(_ data: Data, to printer: PrinterConfig, timeout: TimeInterval = 8) async throws {
        guard let ep = endpoint(for: printer) else { throw PrintError.noPrinter }
        let conn = NWConnection(to: ep, using: .tcp)
        let queue = DispatchQueue(label: "toasttest.print")
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            let lock = NSLock()
            var finished = false
            func finish(_ result: Result<Void, Error>) {
                lock.lock(); defer { lock.unlock() }
                guard !finished else { return }
                finished = true
                conn.cancel()
                cont.resume(with: result)
            }
            conn.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    conn.send(content: data, completion: .contentProcessed { error in
                        if let error { finish(.failure(PrintError.connectionFailed(error.localizedDescription))) } else { finish(.success(())) }
                    })
                case let .failed(err): finish(.failure(PrintError.connectionFailed(err.localizedDescription)))
                case let .waiting(err): finish(.failure(PrintError.connectionFailed(err.localizedDescription)))
                default: break
                }
            }
            conn.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeout) { finish(.failure(PrintError.timeout)) }
        }
    }
}

/// Bonjour discovery of raw-socket printers.
@MainActor
@Observable
final class NetworkPrinterDiscovery {
    struct Found: Identifiable, Hashable { var id: String { name + type }; var name: String; var type: String }
    private(set) var found: [Found] = []
    private(set) var isBrowsing = false
    private var browsers: [NWBrowser] = []

    func start() {
        stop()
        isBrowsing = true
        for type in ["_pdl-datastream._tcp", "_printer._tcp"] {
            let b = NWBrowser(for: .bonjour(type: type, domain: nil), using: .tcp)
            b.browseResultsChangedHandler = { [weak self] results, _ in
                let items = results.compactMap { r -> Found? in
                    if case let .service(name, t, _, _) = r.endpoint { return Found(name: name, type: t) }
                    return nil
                }
                Task { @MainActor in
                    guard let self else { return }
                    self.found = Array(Set(self.found.filter { $0.type != type } + items)).sorted { $0.name < $1.name }
                }
            }
            b.start(queue: .main)
            browsers.append(b)
        }
    }

    func stop() {
        browsers.forEach { $0.cancel() }
        browsers = []
        isBrowsing = false
    }
}

/// Generic BLE ESC/POS printing: connects, finds a writable characteristic, and writes in MTU-sized chunks.
/// Works with the common "BLE serial" thermal printers; vendor-specific SDK printers are not supported.
@MainActor
@Observable
final class BluetoothPrinterManager: NSObject {
    struct Discovered: Identifiable, Hashable { var id: UUID; var name: String; var rssi: Int }
    private(set) var discovered: [Discovered] = []
    private(set) var state: CBManagerState = .unknown
    private(set) var isScanning = false

    @ObservationIgnored private var central: CBCentralManager?
    @ObservationIgnored private var peripherals: [UUID: CBPeripheral] = [:]
    @ObservationIgnored private var writable: [UUID: CBCharacteristic] = [:]
    @ObservationIgnored private var connectWaiters: [UUID: [CheckedContinuation<CBCharacteristic, Error>]] = [:]
    @ObservationIgnored private var poweredOnWaiters: [CheckedContinuation<Void, Error>] = []

    private func ensureCentral() {
        if central == nil { central = CBCentralManager(delegate: self, queue: .main) }
    }

    func startScan() {
        ensureCentral()
        isScanning = true
        if central?.state == .poweredOn { central?.scanForPeripherals(withServices: nil) }
    }

    func stopScan() {
        central?.stopScan()
        isScanning = false
    }

    private func waitPoweredOn() async throws {
        ensureCentral()
        if central?.state == .poweredOn { return }
        if let s = central?.state, s == .unauthorized || s == .unsupported || s == .poweredOff { throw PrintError.bluetoothUnavailable }
        try await withCheckedThrowingContinuation { poweredOnWaiters.append($0) }
    }

    private func characteristic(for id: UUID) async throws -> CBCharacteristic {
        if let c = writable[id], peripherals[id]?.state == .connected { return c }
        try await waitPoweredOn()
        guard let central else { throw PrintError.bluetoothUnavailable }
        let p = peripherals[id] ?? central.retrievePeripherals(withIdentifiers: [id]).first
        guard let p else { throw PrintError.notConnected }
        peripherals[id] = p
        p.delegate = self
        return try await withCheckedThrowingContinuation { cont in
            connectWaiters[id, default: []].append(cont)
            central.connect(p)
            DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
                self?.failWaiters(id, PrintError.timeout)
            }
        }
    }

    func write(_ data: Data, to id: UUID) async throws {
        let c = try await characteristic(for: id)
        guard let p = peripherals[id] else { throw PrintError.notConnected }
        let type: CBCharacteristicWriteType = c.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
        let chunk = max(20, min(180, p.maximumWriteValueLength(for: type)))
        var offset = 0
        while offset < data.count {
            let end = min(offset + chunk, data.count)
            p.writeValue(data.subdata(in: offset..<end), for: c, type: type)
            offset = end
            // Pace writes so inexpensive printers don't overflow their buffers.
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    private func failWaiters(_ id: UUID, _ error: Error) {
        let waiters = connectWaiters.removeValue(forKey: id) ?? []
        waiters.forEach { $0.resume(throwing: error) }
    }

    private func succeedWaiters(_ id: UUID, _ c: CBCharacteristic) {
        let waiters = connectWaiters.removeValue(forKey: id) ?? []
        waiters.forEach { $0.resume(returning: c) }
    }
}

extension BluetoothPrinterManager: CBCentralManagerDelegate, CBPeripheralDelegate {
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let s = central.state
        MainActor.assumeIsolated {
            state = s
            let waiters = poweredOnWaiters
            poweredOnWaiters = []
            if s == .poweredOn {
                if isScanning { central.scanForPeripherals(withServices: nil) }
                waiters.forEach { $0.resume() }
            } else if s != .unknown && s != .resetting {
                waiters.forEach { $0.resume(throwing: PrintError.bluetoothUnavailable) }
            } else {
                poweredOnWaiters = waiters
            }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let name = peripheral.name ?? (advertisementData[CBAdvertisementDataLocalNameKey] as? String)
        let id = peripheral.identifier
        let rssi = RSSI.intValue
        MainActor.assumeIsolated {
            guard let name, !name.isEmpty else { return }
            peripherals[id] = peripheral
            if let i = discovered.firstIndex(where: { $0.id == id }) { discovered[i].rssi = rssi }
            else { discovered.append(Discovered(id: id, name: name, rssi: rssi)) }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        peripheral.discoverServices(nil)
    }

    nonisolated func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        let id = peripheral.identifier
        MainActor.assumeIsolated { failWaiters(id, PrintError.connectionFailed(error?.localizedDescription ?? "unknown")) }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        let id = peripheral.identifier
        MainActor.assumeIsolated { writable[id] = nil }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        let id = peripheral.identifier
        guard let services = peripheral.services, !services.isEmpty else {
            MainActor.assumeIsolated { failWaiters(id, PrintError.noWritableCharacteristic) }
            return
        }
        for s in services { peripheral.discoverCharacteristics(nil, for: s) }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        let id = peripheral.identifier
        let candidate = service.characteristics?.first { $0.properties.contains(.writeWithoutResponse) || $0.properties.contains(.write) }
        let allDiscovered = peripheral.services?.allSatisfy { $0.characteristics != nil } ?? true
        MainActor.assumeIsolated {
            if writable[id] == nil, let candidate {
                writable[id] = candidate
                succeedWaiters(id, candidate)
            } else if allDiscovered && writable[id] == nil {
                failWaiters(id, PrintError.noWritableCharacteristic)
            }
        }
    }
}
