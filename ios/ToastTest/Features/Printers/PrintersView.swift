import SwiftUI
import CoreBluetooth
import POSCore

/// Printer setup: AirPrint, raw-TCP (port 9100) ESC/POS, and generic Bluetooth LE ESC/POS printers.
struct PrintersView: View {
    @Environment(POSStore.self) private var store
    @State private var editing: PrinterConfig?
    @State private var newConnection: PrinterConfig.Connection?

    var body: some View {
        NavigationStack {
            List {
                if store.printers.isEmpty {
                    Section {
                        Text("No printers yet. Receipts can still be previewed and shared as PDF.")
                            .foregroundStyle(Theme.Palette.textSecondary)
                    }
                }
                ForEach(PrinterConfig.Role.allCases) { role in
                    let list = store.printers.filter { $0.role == role }
                    if !list.isEmpty {
                        Section(role.label) {
                            ForEach(list) { p in
                                Button { editing = p } label: { row(p) }
                                    .foregroundStyle(Theme.Palette.textPrimary)
                                    .accessibilityIdentifier("printer.\(p.name)")
                            }
                            .onDelete { idx in idx.map { list[$0] }.forEach(store.deletePrinter) }
                        }
                    }
                }
                Section {
                    ForEach(PrinterConfig.Connection.allCases) { c in
                        Button { editing = PrinterConfig(name: defaultName(c), connection: c, isDefault: !store.printers.contains { $0.isDefault }) } label: {
                            Label("Add \(c.label)", systemImage: icon(c))
                        }
                        .accessibilityIdentifier("printers.add.\(c.rawValue)")
                    }
                } header: { Text("Add Printer") }
                Section("What Works") {
                    VStack(alignment: .leading, spacing: 6) {
                        limit("AirPrint", "Any AirPrint printer (laser/inkjet, and thermal printers that advertise AirPrint). Receipts print as a PDF sized for the paper width.")
                        limit("Network ESC/POS", "LAN/Wi-Fi thermal printers that accept raw ESC/POS on TCP port 9100 (JetDirect). Many Epson TM and Star models offer this mode; check your printer's manual.")
                        limit("Bluetooth LE", "Generic BLE thermal printers that expose a writable serial characteristic and accept ESC/POS.")
                        limit("Not supported", "Classic Bluetooth (MFi) printers, USB/Lightning printers, and printers that need a vendor SDK (e.g. Star or Epson SDK-only modes). Compatibility depends on the exact model, so test with your hardware before relying on it.")
                    }
                    .font(.caption)
                }
            }
            .navigationTitle("Printers")
            .sheet(item: $editing) { PrinterEditor(printer: $0) }
        }
    }

    func defaultName(_ c: PrinterConfig.Connection) -> String {
        switch c { case .airPrint: return "AirPrint Printer"; case .network: return "Network Printer"; case .bluetooth: return "Bluetooth Printer" }
    }

    func icon(_ c: PrinterConfig.Connection) -> String {
        switch c { case .airPrint: return "printer"; case .network: return "network"; case .bluetooth: return "dot.radiowaves.left.and.right" }
    }

    func row(_ p: PrinterConfig) -> some View {
        HStack {
            Image(systemName: icon(p.connection)).foregroundStyle(Theme.Palette.accent)
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(p.name).font(.headline)
                    if p.isDefault { Text("Default").font(.caption2.bold()).foregroundStyle(.white).padding(.horizontal, 6).background(Capsule().fill(Theme.Palette.success)) }
                }
                Text(p.summary).font(.caption).foregroundStyle(Theme.Palette.textSecondary)
                if let r = p.lastTestResult { Text(r).font(.caption2).foregroundStyle(Theme.Palette.textSecondary) }
            }
        }
    }

    func limit(_ title: String, _ text: String) -> some View {
        (Text(title + ": ").bold() + Text(text))
    }
}

struct PrinterEditor: View {
    @Environment(POSStore.self) private var store
    @Environment(PrintService.self) private var printing
    @Environment(\.dismiss) private var dismiss
    @State var printer: PrinterConfig
    @State private var portText = ""
    @State private var working = false
    @State private var result: String?
    @State private var resultIsError = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Printer") {
                    TextField("Name", text: $printer.name).accessibilityIdentifier("printer.name")
                    Picker("Used for", selection: $printer.role) { ForEach(PrinterConfig.Role.allCases) { Text($0.label).tag($0) } }
                    Picker("Paper", selection: $printer.paperWidth) {
                        ForEach(PaperWidth.allCases) { Text($0.label).tag($0) }
                    }
                    .accessibilityIdentifier("printer.paper")
                    LabeledContent("Connection", value: printer.connection.label)
                }
                connectionSection
                Section("Behavior") {
                    Toggle("Default for \(printer.role.label.lowercased())", isOn: $printer.isDefault)
                    Toggle("Print receipts automatically", isOn: $printer.autoPrintReceipts)
                    if printer.connection != .airPrint {
                        Toggle("Kick cash drawer on cash payments", isOn: $printer.openDrawerOnCash)
                        Text("Only for drawers wired to the printer's RJ-11 drawer port.").font(.caption).foregroundStyle(Theme.Palette.textSecondary)
                    }
                }
                Section {
                    Button { test(print: false) } label: { Label("Test Connection", systemImage: "bolt.horizontal") }
                        .accessibilityIdentifier("printer.testConnection")
                    Button { test(print: true) } label: { Label("Print Test Page", systemImage: "doc.text") }
                        .accessibilityIdentifier("printer.testPrint")
                    if working { HStack { ProgressView(); Text("Contacting printer…") } }
                    if let result {
                        Text(result).foregroundStyle(resultIsError ? Theme.Palette.danger : Theme.Palette.success)
                            .accessibilityIdentifier("printer.result")
                    }
                }
                .disabled(working)
            }
            .navigationTitle(printer.name.isEmpty ? "Printer" : printer.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { stopDiscovery(); dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save() }.accessibilityIdentifier("printer.save") }
            }
            .onAppear { portText = String(printer.port) }
            .onDisappear { stopDiscovery() }
        }
    }

    @ViewBuilder var connectionSection: some View {
        switch printer.connection {
        case .airPrint:
            Section {
                if let url = printer.airPrintURL {
                    LabeledContent("Printer", value: url)
                    Button("Ask Each Time Instead") { printer.airPrintURL = nil }
                } else {
                    Text("The system print dialog will open for each receipt.").foregroundStyle(Theme.Palette.textSecondary)
                }
                Button("Choose AirPrint Printer…") {
                    Task {
                        if let picked = await printing.pickAirPrintPrinter() {
                            printer.airPrintURL = picked.url
                            if printer.name == "AirPrint Printer" { printer.name = picked.name }
                        }
                    }
                }
                .accessibilityIdentifier("printer.pickAirPrint")
            } header: { Text("AirPrint") }
        case .network:
            Section {
                TextField("IP address or hostname", text: $printer.host)
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .accessibilityIdentifier("printer.host")
                TextField("Port", text: $portText).keyboardType(.numberPad)
                    .onChange(of: portText) { _, t in if let p = Int(t), (1...65535).contains(p) { printer.port = p } }
                if let b = printer.bonjourName, printer.host.isEmpty { LabeledContent("Bonjour", value: b) }
            } header: { Text("Network (raw TCP)") }
            Section {
                Button(printing.discovery.isBrowsing ? "Stop Searching" : "Search the Local Network") {
                    if printing.discovery.isBrowsing { printing.discovery.stop() } else { printing.discovery.start() }
                }
                ForEach(printing.discovery.found) { f in
                    Button {
                        printer.bonjourName = f.name
                        printer.bonjourType = f.type
                        printer.host = ""
                        if printer.name == "Network Printer" { printer.name = f.name }
                    } label: {
                        HStack {
                            Text(f.name)
                            Spacer()
                            if printer.bonjourName == f.name { Image(systemName: "checkmark") }
                        }
                    }
                }
                if printing.discovery.isBrowsing && printing.discovery.found.isEmpty {
                    Text("Searching for raw-socket printers… Many printers don't advertise; enter the IP from the printer's self-test page.").font(.caption)
                }
            } header: { Text("Discover (Bonjour)") }
        case .bluetooth:
            Section {
                if let id = printer.bluetoothId {
                    LabeledContent("Selected", value: printing.bluetooth.discovered.first { $0.id.uuidString == id }?.name ?? String(id.prefix(8)))
                }
                Button(printing.bluetooth.isScanning ? "Stop Scanning" : "Scan for Bluetooth Printers") {
                    if printing.bluetooth.isScanning { printing.bluetooth.stopScan() } else { printing.bluetooth.startScan() }
                }
                .accessibilityIdentifier("printer.bleScan")
                if printing.bluetooth.state == .poweredOff { Text("Bluetooth is off.").foregroundStyle(Theme.Palette.danger) }
                if printing.bluetooth.state == .unauthorized { Text("Allow Bluetooth for Toast Test in Settings.").foregroundStyle(Theme.Palette.danger) }
                ForEach(printing.bluetooth.discovered.sorted { $0.rssi > $1.rssi }) { d in
                    Button {
                        printer.bluetoothId = d.id.uuidString
                        if printer.name == "Bluetooth Printer" { printer.name = d.name }
                    } label: {
                        HStack {
                            Text(d.name)
                            Spacer()
                            Text("\(d.rssi) dBm").font(.caption.monospacedDigit()).foregroundStyle(Theme.Palette.textSecondary)
                            if printer.bluetoothId == d.id.uuidString { Image(systemName: "checkmark") }
                        }
                    }
                }
            } header: { Text("Bluetooth LE") } footer: {
                Text("Shows nearby named Bluetooth LE devices. Not every device listed is a printer; use Test Connection to confirm it accepts data.")
            }
        }
    }

    func stopDiscovery() {
        printing.discovery.stop()
        printing.bluetooth.stopScan()
    }

    func test(print: Bool) {
        working = true
        result = nil
        let p = printer
        Task {
            do {
                if print {
                    try await printing.testPrint(p)
                    result = "Test page sent."
                } else {
                    result = try await printing.testConnection(p)
                }
                resultIsError = false
            } catch {
                result = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                resultIsError = true
            }
            printer.lastTestResult = "\(Date().formatted(date: .omitted, time: .shortened)): \(result ?? "")"
            working = false
        }
    }

    func save() {
        printer.name = printer.name.trimmingCharacters(in: .whitespaces)
        if printer.name.isEmpty { printer.name = "Printer" }
        if printer.connection == .network && printer.host.isEmpty && printer.bonjourName == nil {
            result = "Enter an IP address or pick a discovered printer."
            resultIsError = true
            return
        }
        if printer.connection == .bluetooth && printer.bluetoothId == nil {
            result = "Scan and choose a Bluetooth printer."
            resultIsError = true
            return
        }
        stopDiscovery()
        store.savePrinter(printer)
        dismiss()
    }
}
