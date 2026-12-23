// Probes what a Mac (for example a GitHub-hosted runner) can virtualize.
// Build: swiftc -O probe.swift -o probe && codesign -s - --entitlements probe.entitlements probe
// Usage: probe [linux-kernel linux-initrd]
import Foundation
import Hypervisor
import Virtualization

func line(_ s: String) { print(s); fflush(stdout) }

func sysctlString(_ name: String) -> String {
    var size = 0
    guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return "n/a" }
    var buf = [CChar](repeating: 0, count: size)
    guard sysctlbyname(name, &buf, &size, nil, 0) == 0 else { return "n/a" }
    return String(cString: buf)
}

func sysctlInt(_ name: String) -> String {
    var v: Int32 = 0
    var size = MemoryLayout<Int32>.size
    guard sysctlbyname(name, &v, &size, nil, 0) == 0 else { return "n/a" }
    return String(v)
}

#if arch(arm64)
let arch = "arm64"
#else
let arch = "x86_64"
#endif
line("arch: \(arch)")
line("macOS: \(ProcessInfo.processInfo.operatingSystemVersionString)")
line("cpu: \(sysctlString("machdep.cpu.brand_string"))")
line("kern.hv_support: \(sysctlInt("kern.hv_support"))")
line("kern.hv_vmm_present (this Mac is itself a VM): \(sysctlInt("kern.hv_vmm_present"))")

// Hypervisor.framework
#if arch(arm64)
let hv = hv_vm_create(nil)
#else
let hv = hv_vm_create(hv_vm_options_t(HV_VM_DEFAULT))
#endif
line("Hypervisor.framework hv_vm_create: \(hv == HV_SUCCESS ? "OK" : "failed (\(hv))")")
if hv == HV_SUCCESS { _ = hv_vm_destroy() }

line("Virtualization.framework VZVirtualMachine.isSupported: \(VZVirtualMachine.isSupported)")

@MainActor func run() async {
    #if arch(arm64)
    do {
        let image: VZMacOSRestoreImage = try await withCheckedThrowingContinuation { c in
            VZMacOSRestoreImage.fetchLatestSupported { c.resume(with: $0) }
        }
        let req = image.mostFeaturefulSupportedConfiguration
        line("macOS guest: latest restore image \(image.buildVersion), supported config: \(req != nil), hardware model supported: \(req?.hardwareModel.isSupported ?? false)")
    } catch {
        line("macOS guest: cannot fetch restore image: \(error.localizedDescription)")
    }
    #else
    line("macOS guest: not available (Virtualization.framework runs macOS guests on Apple silicon only)")
    #endif

    let args = CommandLine.arguments
    guard args.count >= 3 else { line("Linux guest: skipped (no kernel given)"); exit(0) }
    let config = VZVirtualMachineConfiguration()
    let boot = VZLinuxBootLoader(kernelURL: URL(fileURLWithPath: args[1]))
    boot.initialRamdiskURL = URL(fileURLWithPath: args[2])
    boot.commandLine = "console=hvc0"
    config.bootLoader = boot
    config.cpuCount = 1
    config.memorySize = 512 * 1024 * 1024
    let pipe = Pipe()
    let console = VZVirtioConsoleDeviceSerialPortConfiguration()
    console.attachment = VZFileHandleSerialPortAttachment(fileHandleForReading: nil, fileHandleForWriting: pipe.fileHandleForWriting)
    config.serialPorts = [console]
    do {
        try config.validate()
        line("Linux guest: configuration valid")
    } catch {
        line("Linux guest: configuration invalid: \(error.localizedDescription)")
        exit(0)
    }
    let output = NSMutableData()
    let lock = NSLock()
    pipe.fileHandleForReading.readabilityHandler = { h in
        let d = h.availableData
        lock.lock(); output.append(d); lock.unlock()
    }
    let vm = VZVirtualMachine(configuration: config)
    let started = Date()
    do {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            vm.start { c.resume(with: $0) }
        }
        line("Linux guest: started")
    } catch {
        line("Linux guest: start failed: \(error.localizedDescription)")
        exit(0)
    }
    for _ in 0..<60 {
        try? await Task.sleep(nanoseconds: 500_000_000)
        lock.lock(); let text = String(decoding: output as Data, as: UTF8.self); lock.unlock()
        if text.contains("Linux version") {
            line(String(format: "Linux guest: kernel booted (console printed 'Linux version' after %.1f s)", Date().timeIntervalSince(started)))
            exit(0)
        }
    }
    lock.lock(); let tail = String(decoding: (output as Data).suffix(400), as: UTF8.self); lock.unlock()
    line("Linux guest: no kernel output within 30 s. Console tail: \(tail)")
    exit(0)
}

Task { @MainActor in await run() }
dispatchMain()
