import Foundation
import POSCore

struct PrinterConfig: Codable, Identifiable, Hashable {
    enum Connection: String, Codable, CaseIterable, Identifiable {
        case airPrint, network, bluetooth
        var id: String { rawValue }
        var label: String {
            switch self {
            case .airPrint: return "AirPrint"
            case .network: return "Network (ESC/POS, port 9100)"
            case .bluetooth: return "Bluetooth LE (ESC/POS)"
            }
        }
    }

    enum Role: String, Codable, CaseIterable, Identifiable {
        case receipt, kitchen
        var id: String { rawValue }
        var label: String { self == .receipt ? "Receipts" : "Kitchen / Bar Tickets" }
    }

    var id: String = UUID().uuidString
    var name: String
    var connection: Connection
    var role: Role = .receipt
    var paperWidth: PaperWidth = .mm80
    /// Network printers: IP/hostname and raw port (usually 9100).
    var host: String = ""
    var port: Int = 9100
    /// Network printers found by Bonjour (used when host is empty).
    var bonjourName: String?
    var bonjourType: String?
    /// AirPrint printer URL chosen in the system picker (nil = ask each time).
    var airPrintURL: String?
    /// CoreBluetooth peripheral identifier.
    var bluetoothId: String?
    var isDefault: Bool = true
    var autoPrintReceipts: Bool = false
    var openDrawerOnCash: Bool = false
    var lastTestResult: String?

    var summary: String {
        switch connection {
        case .airPrint: return "AirPrint · \(paperWidth.label)" + (airPrintURL == nil ? " · choose printer each time" : "")
        case .network: return host.isEmpty ? "Bonjour: \(bonjourName ?? "?") · \(paperWidth.label)" : "\(host):\(port) · \(paperWidth.label)"
        case .bluetooth: return "Bluetooth · \(paperWidth.label)"
        }
    }
}

enum PrintError: LocalizedError {
    case noPrinter, timeout, connectionFailed(String), bluetoothUnavailable, notConnected, cancelled, noWritableCharacteristic

    var errorDescription: String? {
        switch self {
        case .noPrinter: return "No printer configured. Add one in Printers."
        case .timeout: return "The printer did not respond in time."
        case let .connectionFailed(m): return "Printer connection failed: \(m)"
        case .bluetoothUnavailable: return "Bluetooth is off or not permitted."
        case .notConnected: return "Printer is not connected."
        case .cancelled: return "Printing was cancelled."
        case .noWritableCharacteristic: return "This Bluetooth device does not expose a printable (writable) channel."
        }
    }
}
