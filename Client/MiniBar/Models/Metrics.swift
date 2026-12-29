import SwiftUI
import Combine

public struct DiskVolumeItem: Codable, Identifiable {
    public var id: String { mountPoint }
    public let name: String
    public let mountPoint: String
    public let totalBytes: UInt64
    public let freeBytes: UInt64
    public let usedPercent: Double
    public let smartStatus: String
}

public struct KernelHealthInfo: Codable {
    public let wiredMB: Int
    public let wiredPercent: Double
    public let openFiles: Int
    public let maxFiles: Int
    public let maxProc: Int
    public let mbufLimReached: Int
    public let mbufLimRecent60s: Int?
    public let mbufCount: Int
    public let zleakActive: Int
    public let recentAlerts: Int?

    public func healthLevel(processCount: Int) -> Int {
        let fileRatio = maxFiles > 0 ? Double(openFiles) / Double(maxFiles) : 0.0
        let procRatio = maxProc > 0 ? Double(processCount) / Double(maxProc) : 0.0
        let recentMbuf = mbufLimRecent60s ?? 0

        if zleakActive > 0 || (recentAlerts ?? 0) > 0 || recentMbuf >= 50_000 || wiredPercent >= 72.0 || fileRatio >= 0.85 || procRatio >= 0.85 {
            return 3
        }
        if recentMbuf >= 5_000 || wiredPercent >= 60.0 || fileRatio >= 0.70 || procRatio >= 0.70 {
            return 2
        }
        return 1
    }
}

public struct ContentCachingInfo: Codable {
    public let active: Bool
    public let activated: Bool
    public let cacheStatus: String
    public let registrationStatus: Int
    public let actualUsedBytes: UInt64
    public let cacheUsedBytes: UInt64
    public let cacheLimitBytes: UInt64
    public let cachePressure: Double
    public let returnedToClientsBytes: UInt64
    public let storedFromOriginBytes: UInt64
    public let macSoftwareBytes: UInt64
    public let iosSoftwareBytes: UInt64
    public let icloudBytes: UInt64
    public let moviesBytes: UInt64
    public let otherBytes: UInt64
}

public struct MetricsData: Codable {
    public let uptimeSeconds: Int
    public let loadAvg: [Double]
    public let cpuUsage: Double
    public let cpuTemp: Double
    public let powerWatts: Double
    public let memUsedMB: Int
    public let memTotalMB: Int
    public let memPercent: Double
    public let memPressurePercent: Double?
    public let memPressureLevel: Int?
    public let swapUsedMB: Int?
    public let netRxBytesPerSec: UInt64
    public let netTxBytesPerSec: UInt64
    public let totalRxBytes: UInt64?
    public let totalTxBytes: UInt64?
    public let diskReadBytesPerSec: UInt64
    public let diskWriteBytesPerSec: UInt64
    public let processCount: Int?
    public let topProcesses: [TopProcessItem]
    public let diskVolumes: [DiskVolumeItem]?
    public let kernelHealth: KernelHealthInfo?
    public let contentCaching: ContentCachingInfo?
}

public struct TopProcessItem: Codable {
    public let name: String
    public let cpu: Double
    public let memMB: Int
}

@MainActor
public final class MonitorViewModel: ObservableObject {
    @AppStorage("serverIP") public var serverIP: String = "192.168.31.25"
    @AppStorage("serverPort") public var serverPort: Int = 29876

    @Published public var data: MetricsData?
    @Published public var isOnline: Bool = false {
        didSet { updateOfflineBlinkTimer() }
    }
    @Published public var offlineLedOn: Bool = true

    @Published public var cpuHistory: [Double] = Array(repeating: 0.0, count: 18)
    @Published public var memPressureHistory: [Double] = Array(repeating: 0.0, count: 18)
    @Published public var netRxHistory: [Double] = Array(repeating: 0.0, count: 18)
    @Published public var netTxHistory: [Double] = Array(repeating: 0.0, count: 18)
    @Published public var diskReadHistory: [Double] = Array(repeating: 0.0, count: 18)
    @Published public var diskWriteHistory: [Double] = Array(repeating: 0.0, count: 18)

    private var webSocketTask: URLSessionWebSocketTask?
    private var pingTimer: Timer?
    private var offlineBlinkTimer: Timer?
    private var isDisplaySleeping: Bool = false
    private var urlSession: URLSession?
    private var reconnectWorkItem: DispatchWorkItem?

    public init() {
        setupSession()
        updateOfflineBlinkTimer()
        connectWebSocket()
    }

    public func setDisplaySleeping(_ sleeping: Bool) {
        isDisplaySleeping = sleeping
        updateOfflineBlinkTimer()
    }

    private func updateOfflineBlinkTimer() {
        let shouldBlink = !isOnline && !isDisplaySleeping
        if shouldBlink {
            guard offlineBlinkTimer == nil else { return }
            offlineLedOn = true
            offlineBlinkTimer = Timer.scheduledTimer(withTimeInterval: 0.65, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.offlineLedOn.toggle()
                }
            }
        } else {
            offlineBlinkTimer?.invalidate()
            offlineBlinkTimer = nil
            if !offlineLedOn {
                offlineLedOn = true
            }
        }
    }

    private func setupSession() {
        let config = URLSessionConfiguration.ephemeral
        config.connectionProxyDictionary = [:]
        config.timeoutIntervalForRequest = 3.0
        config.waitsForConnectivity = false
        self.urlSession = URLSession(configuration: config)
    }

    public func connectWebSocket() {
        disconnect()

        guard let session = urlSession,
              let url = URL(string: "ws://\(serverIP):\(serverPort)") else { return }

        let task = session.webSocketTask(with: url)
        self.webSocketTask = task
        task.resume()

        listenMessage(for: task)
        startHeartbeat()
    }

    public func fetch() { connectWebSocket() }
    public func startPolling() { connectWebSocket() }

    private func listenMessage(for task: URLSessionWebSocketTask) {
        task.receive { [weak self] result in
            Task { @MainActor [weak self] in
                guard let self = self, self.webSocketTask === task else { return }
                switch result {
                case .success(let message):
                    self.isOnline = true
                    switch message {
                    case .data(let data):
                        self.handleIncomingData(data)
                    case .string(let text):
                        if let data = text.data(using: .utf8) {
                            self.handleIncomingData(data)
                        }
                    @unknown default:
                        break
                    }
                    self.listenMessage(for: task)

                case .failure:
                    self.isOnline = false
                    self.reconnectAfterDelay()
                }
            }
        }
    }

    private func handleIncomingData(_ payloadData: Data) {
        if let decoded = try? JSONDecoder().decode(MetricsData.self, from: payloadData) {
            self.data = decoded

            updateHistory(&cpuHistory, newRatio: decoded.cpuUsage / 100.0)
            updateHistory(&memPressureHistory, newRatio: (decoded.memPressurePercent ?? 0.0) / 100.0)
            updateHistory(&netRxHistory, newRatio: min(Double(decoded.netRxBytesPerSec) / (1024 * 1024 * 10), 1.0))
            updateHistory(&netTxHistory, newRatio: min(Double(decoded.netTxBytesPerSec) / (1024 * 1024 * 5), 1.0))
            updateHistory(&diskReadHistory, newRatio: min(Double(decoded.diskReadBytesPerSec) / (1024 * 1024 * 20), 1.0))
            updateHistory(&diskWriteHistory, newRatio: min(Double(decoded.diskWriteBytesPerSec) / (1024 * 1024 * 20), 1.0))
        }
    }

    private func updateHistory(_ array: inout [Double], newRatio: Double) {
        array.append(max(0.0, min(1.0, newRatio)))
        if array.count > 18 { array.removeFirst() }
    }

    private func startHeartbeat() {
        pingTimer?.invalidate()
        pingTimer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self = self, let task = self.webSocketTask else { return }
                task.sendPing { [weak self] error in
                    if error != nil {
                        Task { @MainActor [weak self] in
                            guard let self = self, self.webSocketTask === task else { return }
                            self.isOnline = false
                        }
                    }
                }
            }
        }
    }

    private func reconnectAfterDelay() {
        disconnect()
        let item = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                self?.connectWebSocket()
            }
        }
        reconnectWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0, execute: item)
    }

    public func disconnect() {
        reconnectWorkItem?.cancel()
        reconnectWorkItem = nil
        pingTimer?.invalidate()
        pingTimer = nil
        webSocketTask?.cancel(with: .goingAway, reason: nil)
        webSocketTask = nil
    }
}
