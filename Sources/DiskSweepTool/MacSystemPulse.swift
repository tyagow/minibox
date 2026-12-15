import Darwin
import Foundation

/// Thermal level mapped cleanly from `ProcessInfo.ThermalState`.
public enum MacThermalLevel: String, Codable, Sendable, Comparable {
    case nominal
    case fair
    case serious
    case critical

    private var rank: Int {
        switch self {
        case .nominal: 0
        case .fair: 1
        case .serious: 2
        case .critical: 3
        }
    }

    public static func < (lhs: MacThermalLevel, rhs: MacThermalLevel) -> Bool {
        lhs.rank < rhs.rank
    }

    public var label: String {
        switch self {
        case .nominal: "Normal"
        case .fair: "Morno"
        case .serious: "Quente"
        case .critical: "Crítico"
        }
    }

    public init(thermalState: ProcessInfo.ThermalState) {
        switch thermalState {
        case .nominal: self = .nominal
        case .fair: self = .fair
        case .serious: self = .serious
        case .critical: self = .critical
        @unknown default: self = .nominal
        }
    }
}

/// Aggregated resource usage for a process family (e.g. `28× swift-frontend`).
public struct MacProcessGroup: Identifiable, Equatable, Sendable {
    public var id: String { name }
    public let name: String
    public let count: Int
    public let totalCPUPercent: Double
    public let totalMemoryBytes: Int64
    public let samplePID: Int32

    public init(name: String, count: Int, totalCPUPercent: Double, totalMemoryBytes: Int64, samplePID: Int32) {
        self.name = name
        self.count = count
        self.totalCPUPercent = totalCPUPercent
        self.totalMemoryBytes = totalMemoryBytes
        self.samplePID = samplePID
    }
}

/// A live Swift / Xcode build or test process identified from the process table.
public struct MacActiveBuild: Identifiable, Equatable, Sendable {
    public var id: Int32 { pid }
    public let pid: Int32
    public let tool: String
    public let elapsed: String
    public let workspaceLabel: String
    public let commandPreview: String

    public init(pid: Int32, tool: String, elapsed: String, workspaceLabel: String, commandPreview: String) {
        self.pid = pid
        self.tool = tool
        self.elapsed = elapsed
        self.workspaceLabel = workspaceLabel
        self.commandPreview = commandPreview
    }
}

/// A currently booted iOS / watchOS Simulator device.
public struct MacBootedSimulator: Identifiable, Equatable, Sendable {
    public var id: String { udid }
    public let udid: String
    public let name: String
    public let runtime: String

    public init(udid: String, name: String, runtime: String) {
        self.udid = udid
        self.name = name
        self.runtime = runtime
    }
}

/// Live snapshot of M4 CPU load, RAM/Swap pressure, thermal state, simulators, and process families.
public struct MacSystemPulseSnapshot: Equatable, Sendable {
    public let capturedAt: Date
    public let cpuCoreCount: Int
    public let load1m: Double
    public let load5m: Double
    public let load15m: Double
    public let physicalMemoryBytes: Int64
    public let memoryUsedBytes: Int64
    public let memoryFreePercent: Int
    public let swapTotalBytes: Int64
    public let swapUsedBytes: Int64
    public let thermal: MacThermalLevel
    public let totalProcessCount: Int
    public let topByCPU: [MacProcessGroup]
    public let topByMemory: [MacProcessGroup]
    public let activeBuilds: [MacActiveBuild]
    public let bootedSimulators: [MacBootedSimulator]

    public init(
        capturedAt: Date = Date(),
        cpuCoreCount: Int = max(1, ProcessInfo.processInfo.activeProcessorCount),
        load1m: Double = 0,
        load5m: Double = 0,
        load15m: Double = 0,
        physicalMemoryBytes: Int64 = Int64(ProcessInfo.processInfo.physicalMemory),
        memoryUsedBytes: Int64 = 0,
        memoryFreePercent: Int = 100,
        swapTotalBytes: Int64 = 0,
        swapUsedBytes: Int64 = 0,
        thermal: MacThermalLevel = .nominal,
        totalProcessCount: Int = 0,
        topByCPU: [MacProcessGroup] = [],
        topByMemory: [MacProcessGroup] = [],
        activeBuilds: [MacActiveBuild] = [],
        bootedSimulators: [MacBootedSimulator] = []
    ) {
        self.capturedAt = capturedAt
        self.cpuCoreCount = max(1, cpuCoreCount)
        self.load1m = load1m
        self.load5m = load5m
        self.load15m = load15m
        self.physicalMemoryBytes = physicalMemoryBytes
        self.memoryUsedBytes = memoryUsedBytes
        self.memoryFreePercent = min(100, max(0, memoryFreePercent))
        self.swapTotalBytes = swapTotalBytes
        self.swapUsedBytes = swapUsedBytes
        self.thermal = thermal
        self.totalProcessCount = totalProcessCount
        self.topByCPU = topByCPU
        self.topByMemory = topByMemory
        self.activeBuilds = activeBuilds
        self.bootedSimulators = bootedSimulators
    }

    public var swapUsedGB: Double {
        Double(swapUsedBytes) / 1_073_741_824.0
    }

    public var loadRatio: Double {
        load1m / Double(max(1, cpuCoreCount))
    }

    public var health: DiskVolumeSnapshot.Health {
        if swapUsedGB >= 14 || loadRatio >= 4.0 || bootedSimulators.count >= 4 || thermal >= .serious {
            return .critical
        }
        if swapUsedGB >= 8 || loadRatio >= 2.0 || bootedSimulators.count >= 2 || thermal == .fair {
            return .attention
        }
        return .healthy
    }

    public var bottleneckSummary: String {
        var reasons: [String] = []
        if bootedSimulators.count >= 2 {
            reasons.append("\(bootedSimulators.count) simuladores ligados")
        }
        if swapUsedGB >= 6 {
            reasons.append("Swap \(DiskSweepFormatter.bytes(swapUsedBytes))")
        }
        if loadRatio >= 2.0 {
            reasons.append(String(format: "Load %.0f / %d cores", load1m, cpuCoreCount))
        }
        if !activeBuilds.isEmpty {
            reasons.append(activeBuilds.count == 1 ? "1 build Swift ativo" : "\(activeBuilds.count) builds Swift ativos")
        }
        if thermal >= .serious {
            reasons.append("Térmica: \(thermal.label)")
        }
        if reasons.isEmpty {
            return String(format: "M4 leve · Load %.1f / %d cores · Swap %@", load1m, cpuCoreCount, DiskSweepFormatter.bytes(swapUsedBytes))
        }
        return reasons.joined(separator: " · ")
    }
}

/// Native macOS collector for CPU load, Mach VM memory, swap, thermal state, process groups, and booted simulators.
public enum MacSystemPulseCollector {
    public static func capture() -> MacSystemPulseSnapshot {
        let cores = max(1, ProcessInfo.processInfo.activeProcessorCount)
        let load = readLoadAverages()
        let physical = Int64(ProcessInfo.processInfo.physicalMemory)
        let mem = readMemoryStats(physicalBytes: physical)
        let swap = readSwapUsage()
        let thermal = MacThermalLevel(thermalState: ProcessInfo.processInfo.thermalState)

        let psText = runTool("/bin/ps", arguments: ["-axo", "pid,pcpu,rss,etime,comm,args"], timeoutSeconds: 4) ?? ""
        let parsedProcs = parseProcessTable(psText)

        let simJSON = runTool("/usr/bin/xcrun", arguments: ["simctl", "list", "devices", "booted", "-j"], timeoutSeconds: 4) ?? ""
        let sims = parseBootedSimulatorsJSON(simJSON)

        return MacSystemPulseSnapshot(
            capturedAt: Date(),
            cpuCoreCount: cores,
            load1m: load.0,
            load5m: load.1,
            load15m: load.2,
            physicalMemoryBytes: physical,
            memoryUsedBytes: mem.usedBytes,
            memoryFreePercent: mem.freePercent,
            swapTotalBytes: swap.totalBytes,
            swapUsedBytes: swap.usedBytes,
            thermal: thermal,
            totalProcessCount: parsedProcs.totalCount,
            topByCPU: parsedProcs.topByCPU,
            topByMemory: parsedProcs.topByMemory,
            activeBuilds: parsedProcs.activeBuilds,
            bootedSimulators: sims
        )
    }

    /// Reads the raw process command-line list for active-worktree protection in `DiskSweepScanner`.
    public static func captureActiveProcessArgsText() -> String {
        runTool("/bin/ps", arguments: ["-axo", "args"], timeoutSeconds: 3) ?? ""
    }

    // MARK: - Actions (Safe & Explicit)

    @discardableResult
    public static func shutdownSimulator(udid: String) -> Bool {
        let trimmed = udid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        return runToolExitCode("/usr/bin/xcrun", arguments: ["simctl", "shutdown", trimmed], timeoutSeconds: 15) == 0
    }

    @discardableResult
    public static func shutdownAllSimulators() -> Bool {
        runToolExitCode("/usr/bin/xcrun", arguments: ["simctl", "shutdown", "all"], timeoutSeconds: 20) == 0
    }

    /// Sends SIGTERM only if the PID still belongs to a known build/test runner (`swift-build`, `swift-test`, `xcodebuild`).
    @discardableResult
    public static func terminateBuild(pid: Int32) -> Bool {
        guard pid > 1 else { return false }
        let cmd = runTool("/bin/ps", arguments: ["-p", "\(pid)", "-o", "comm="], timeoutSeconds: 2)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let basename = (cmd as NSString).lastPathComponent
        let allowed = ["swift-build", "swift-test", "swiftpm-testing-helper", "xcodebuild"]
        guard allowed.contains(basename) else { return false }
        return Darwin.kill(pid, SIGTERM) == 0
    }

    // MARK: - Native Darwin / Mach Probes

    private static func readLoadAverages() -> (Double, Double, Double) {
        var averages = [Double](repeating: 0, count: 3)
        let count = getloadavg(&averages, 3)
        guard count == 3 else { return (0, 0, 0) }
        return (averages[0], averages[1], averages[2])
    }

    private static func readSwapUsage() -> (totalBytes: Int64, usedBytes: Int64) {
        var usage = xsw_usage()
        var size = MemoryLayout<xsw_usage>.stride
        let result = sysctlbyname("vm.swapusage", &usage, &size, nil, 0)
        guard result == 0 else { return (0, 0) }
        return (Int64(usage.xsu_total), Int64(usage.xsu_used))
    }

    private static func readMemoryStats(physicalBytes: Int64) -> (usedBytes: Int64, freePercent: Int) {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let host = mach_host_self()
        let kr: kern_return_t = withUnsafeMutablePointer(to: &stats) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics64(host, HOST_VM_INFO64, intPtr, &count)
            }
        }
        guard kr == KERN_SUCCESS, physicalBytes > 0 else { return (0, 50) }
        var vmPageSize: vm_size_t = 0
        host_page_size(host, &vmPageSize)
        let pageSize = Int64(vmPageSize > 0 ? vmPageSize : 16_384)
        let active = Int64(stats.active_count) * pageSize
        let wired = Int64(stats.wire_count) * pageSize
        let compressed = Int64(stats.compressor_page_count) * pageSize
        let used = min(physicalBytes, active + wired + compressed)
        let freeFraction = max(0, min(1, Double(physicalBytes - used) / Double(physicalBytes)))
        return (used, Int((freeFraction * 100).rounded()))
    }

    // MARK: - Pure Parsers (100% Unit-Testable)

    public struct ParsedProcessTable: Equatable, Sendable {
        public let totalCount: Int
        public let topByCPU: [MacProcessGroup]
        public let topByMemory: [MacProcessGroup]
        public let activeBuilds: [MacActiveBuild]
    }

    public static func parseProcessTable(_ output: String) -> ParsedProcessTable {
        struct Accumulator {
            var count = 0
            var cpu = 0.0
            var rssBytes: Int64 = 0
            var samplePID: Int32 = 0
        }

        let lines = output.components(separatedBy: .newlines).dropFirst()
        var groups: [String: Accumulator] = [:]
        var builds: [MacActiveBuild] = []
        var total = 0

        for rawLine in lines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            let parts = trimmed.split(maxSplits: 5, omittingEmptySubsequences: true, whereSeparator: \.isWhitespace)
            guard parts.count >= 5,
                  let pid = Int32(parts[0]),
                  let cpu = Double(parts[1]),
                  let rssKB = Int64(parts[2]) else { continue }
            total += 1

            let elapsed = String(parts[3])
            let commRaw = String(parts[4])
            let argsRaw = parts.count >= 6 ? String(parts[5]) : commRaw
            let name = normalizeProcessGroupName(comm: commRaw, args: argsRaw)

            var acc = groups[name] ?? Accumulator()
            acc.count += 1
            acc.cpu += cpu
            acc.rssBytes += rssKB * 1024
            if acc.samplePID == 0 { acc.samplePID = pid }
            groups[name] = acc

            let commBase = (commRaw as NSString).lastPathComponent
            if ["swift-build", "swift-test", "xcodebuild"].contains(commBase) {
                let ws = extractWorkspaceLabel(from: argsRaw)
                builds.append(MacActiveBuild(
                    pid: pid,
                    tool: commBase,
                    elapsed: elapsed,
                    workspaceLabel: ws,
                    commandPreview: String(argsRaw.prefix(120))
                ))
            }
        }

        let allGroups = groups.map { name, acc in
            MacProcessGroup(
                name: name,
                count: acc.count,
                totalCPUPercent: acc.cpu,
                totalMemoryBytes: acc.rssBytes,
                samplePID: acc.samplePID
            )
        }

        let topCPU = allGroups
            .sorted { $0.totalCPUPercent > $1.totalCPUPercent }
            .prefix(8)
            .map { $0 }

        let topMem = allGroups
            .sorted { $0.totalMemoryBytes > $1.totalMemoryBytes }
            .prefix(8)
            .map { $0 }

        return ParsedProcessTable(
            totalCount: total,
            topByCPU: topCPU,
            topByMemory: topMem,
            activeBuilds: builds
        )
    }

    private static func normalizeProcessGroupName(comm: String, args: String) -> String {
        if comm.contains("CoreSimulator") || args.contains("iPhoneOS.SimulatorRuntime") || comm.hasSuffix("launchd_sim") {
            return "iOS Simulator (daemons)"
        }
        if comm.contains("Google Chrome") || args.contains("Google Chrome") {
            return "Google Chrome"
        }
        if comm.contains("Virtualization.VirtualMachine") {
            return "Docker / VM"
        }
        if comm.contains("T3 Code") || args.contains("T3 Code") {
            return "T3 Code"
        }
        return (comm as NSString).lastPathComponent
    }

    private static func extractWorkspaceLabel(from args: String) -> String {
        if let range = args.range(of: #"\.t3/worktrees/[^/\s]+/([^/\s]+)"#, options: .regularExpression) {
            return String(args[range])
        }
        if let range = args.range(of: #"workspace/[^/\s]+(/[^/\s]+)?"#, options: .regularExpression) {
            return String(args[range])
        }
        if let range = args.range(of: #"--filter\s+[^\s]+"#, options: .regularExpression) {
            return String(args[range])
        }
        return "workspace local"
    }

    public static func parseBootedSimulatorsJSON(_ jsonString: String) -> [MacBootedSimulator] {
        guard let data = jsonString.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let devicesByRuntime = root["devices"] as? [String: [[String: Any]]] else {
            return []
        }

        var result: [MacBootedSimulator] = []
        for (runtimeKey, devices) in devicesByRuntime {
            let prettyRuntime = runtimeKey
                .replacingOccurrences(of: "com.apple.CoreSimulator.SimRuntime.", with: "")
                .replacingOccurrences(of: "-", with: " ")
            for device in devices {
                guard (device["state"] as? String) == "Booted",
                      let udid = device["udid"] as? String,
                      let name = device["name"] as? String else { continue }
                result.append(MacBootedSimulator(udid: udid, name: name, runtime: prettyRuntime))
            }
        }
        return result.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    // MARK: - Subprocess Helper

    private static func runTool(_ path: String, arguments: [String], timeoutSeconds: TimeInterval) -> String? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: path)
        proc.arguments = arguments
        let outPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = FileHandle.nullDevice

        do {
            try proc.run()
        } catch {
            return nil
        }

        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while proc.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.02)
        }
        if proc.isRunning {
            proc.terminate()
            return nil
        }
        let data = outPipe.fileHandleForReading.readDataToEndOfFile()
        return String(data: data, encoding: .utf8)
    }

    private static func runToolExitCode(_ path: String, arguments: [String], timeoutSeconds: TimeInterval) -> Int32 {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: path)
        proc.arguments = arguments
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
        } catch {
            return -1
        }
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while proc.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.03)
        }
        if proc.isRunning {
            proc.terminate()
            return -1
        }
        return proc.terminationStatus
    }
}
