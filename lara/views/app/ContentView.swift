//
//  ContentView.swift
//  lara
//
//  Created by ruter on 23.03.26.
//

import SwiftUI
import UniformTypeIdentifiers
import Darwin
import CoreTelephony

struct ContentView: View {
    @EnvironmentObject private var mgr: laramgr
    @AppStorage("selectedMethod") private var selectedmethod: method = .hybrid
    @AppStorage("logsdisplaymode") private var selectedlogsdisplaymode: logsdisplaymode = .toolbar
    
    @State private var showSettings: Bool = false
    @State private var dlingkcache: Bool = false
    @State private var fetchingProfile: Bool = false
    @State private var apnBusy: Bool = false
    @State private var apnStatus: String = ""
    @State private var apnUidPrepared: Bool = false
    @State private var showAPNEditor: Bool = false
    
    init() {
        globallogger.capture()
    }
    
    var body: some View {
        NavigationStack {
            List {
                KRWSection
                APNSection
                InlineLogsView()
            }
            .navigationTitle("APN Enabler")
            .sheet(isPresented: $showAPNEditor) {
                CarrierDirectoryView(onClose: { self.showAPNEditor = false })
                    .environmentObject(mgr)
            }
        }
        .onAppear {
            if !mgr.profileReady && !fetchingProfile {
                fetchSignedProfile()
            }
        }
    }

    private func fetchSignedProfile() {
        guard !fetchingProfile else { return }
        fetchingProfile = true
        RemoteProfileUpdater.shared.refreshProfile { ok, status in
            DispatchQueue.main.async {
                offsets_init()
                mgr.profileReady = lara_profile_ready()
                fetchingProfile = false
                print("[profileui] fetch result=\(ok ? 1 : 0) status=\(status) ready=\(mgr.profileReady ? 1 : 0)")
                fflush(stdout)
            }
        }
    }
    
    private var AlertsSection: some View {
        Section {
            if !mgr.hasOffsets {
                PlainAlert(title: "No offsets found!", icon: "exclamationmark.triangle.fill", text: "Kernelcache offsets are missing. Click \"Run Exploit\" and then fetch the offsets.")
            }
        }
    }
    
    private var KRWSection: some View {
        Section {
            LabeledContent(content: {
                if mgr.dsready {
                    Image(systemName: "checkmark.circle")
                } else if mgr.dsrunning {
                    VStack(alignment: .trailing, spacing: 2) {
                        HStack {
                            Text("\(Int(mgr.dsprogress * 100))%")
                            ProgressView()
                        }
                        if !mgr.dsstatus.isEmpty {
                            Text(mgr.dsstatus)
                                .font(.caption2)
                                .foregroundColor(.secondary)
                                .multilineTextAlignment(.trailing)
                        }
                    }
                } else if mgr.dsattempted && mgr.dsfailed {
                    Image(systemName: "xmark.circle")
                }
            }) {
                Button((mgr.dsattempted && mgr.dsfailed) ? "Retry Exploit" : "Run Exploit", action: {
                    offsets_init()
                    mgr.profileReady = lara_profile_ready()
                    mgr.run()
                })
                .disabled(mgr.dsready || mgr.dsrunning || isdebugged() || !mgr.profileReady)
            }
            if mgr.dsrunning {
                Button("Cancel Exploit", role: .destructive) {
                    mgr.cancelRun()
                }
            }
            if !mgr.profileReady && !mgr.dsrunning && !mgr.dsready {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("Unsupported device or iOS build: no signed profile available"))
                        .font(.footnote)
                        .foregroundColor(.red)
                    Text(String(format: "%@ / %@", String(cString: lara_profile_current_machine()), String(cString: lara_profile_current_build())))
                        .font(.caption2)
                        .foregroundColor(.secondary)
                        .monospaced()
                    Text(L("This exploit supports iOS 27.0–27.2.1 with a signed profile. Refresh the profile cache or use a supported build."))
                        .font(.caption2)
                        .foregroundColor(.secondary)
                    Button(action: { fetchSignedProfile() }) {
                        if fetchingProfile {
                            HStack { Text(L("Fetching Signed Profile...")); ProgressView() }
                        } else {
                            Text(L("Fetch Signed Profile"))
                        }
                    }
                    .disabled(fetchingProfile)
                }
            } else if !mgr.dsstatus.isEmpty && !mgr.dsready && !mgr.dsrunning {
                Text(mgr.dsstatus)
                    .font(.footnote)
                    .foregroundColor(mgr.dsfailed ? .red : .secondary)
            }
            
            if mgr.mteSafeMode && mgr.dsready {
                Text(L("MTE hardware detected: socket-carrier-only mode; ANE DMA disabled."))
                    .font(.caption2)
                    .foregroundColor(.orange)
            } else if mgr.mteDegradedMode && mgr.dsready {
                Text(L("MTE hardware: socket carrier unavailable; ANE fallback active (may be unstable)."))
                    .font(.caption2)
                    .foregroundColor(.orange)
            }
            if !mgr.hasOffsets {
                Button {
                    guard !dlingkcache else { return }
                    dlingkcache = true

                    DispatchQueue.global(qos: .userInitiated).async {
                        let fetched = fetchkcache()

                        if fetched {
                            let dlkc = dlkcache()
                            DispatchQueue.main.async {
                                mgr.hasOffsets = dlkc
                                dlingkcache = false
                            }
                            return
                        }

                        DispatchQueue.main.async {
                            mgr.hasOffsets = false
                            dlingkcache = false
                        }
                    }
                } label: {
                    if dlingkcache {
                        HStack {
                            Text("Fetching Kernelcache...")
                            Spacer()
                            ProgressView()
                        }
                    } else {
                        Text("Fetch Kernelcache")
                    }
                }
                .disabled(dlingkcache || !mgr.dsready)
            } else {
                if selectedmethod == .hybrid {
                    LabeledContent(content: {
                        if mgr.vfsready && mgr.sbxready {
                            Image(systemName: "checkmark.circle")
                        } else if mgr.vfsrunning || mgr.sbxrunning {
                            HStack {
                                Text("Running...")
                                ProgressView()
                            }
                        } else if (mgr.vfsattempted && mgr.vfsfailed) || (mgr.sbxattempted && mgr.sbxfailed) {
                            Image(systemName: "xmark.circle")
                        }
                    }) {
                        Button("Initialize System", action: {
                            mgr.vfsinit { _ in
                                mgr.sbxescape()
                            }
                        })
                        .disabled(!mgr.hasOffsets || !mgr.dsready || mgr.vfsrunning || mgr.sbxrunning || (mgr.vfsready && mgr.sbxready))
                    }
                    // VFS-only path for A19 MTE devices / Font Overwrite:
                    // separate row so the two buttons never render as one
                    // combined "Initialize System Font Overwrite" label.
                    LabeledContent(content: {
                        if mgr.vfsready {
                            Image(systemName: "checkmark.circle")
                        } else if mgr.vfsrunning {
                            HStack {
                                Text("Running...")
                                ProgressView()
                            }
                        } else if mgr.vfsattempted && mgr.vfsfailed {
                            Image(systemName: "xmark.circle")
                        }
                    }) {
                        VStack(alignment: .leading, spacing: 2) {
                            Button(L("Font Overwrite")) {
                                mgr.vfsinit()
                            }
                            .disabled(!mgr.hasOffsets || !mgr.dsready || mgr.vfsrunning || mgr.sbxrunning || mgr.vfsready)
                            Text(L("VFS only (skips sandbox escape)"))
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        }
                    }
                }
                
                // initalize vfs
                if selectedmethod == .vfs {
                    LabeledContent(content: {
                        if mgr.vfsready {
                            Image(systemName: "checkmark.circle")
                        } else if mgr.vfsrunning {
                            HStack {
                                Text("\(Int(mgr.dsprogress * 100))%")
                                ProgressView()
                            }
                        } else if mgr.vfsattempted && mgr.vfsfailed {
                            Image(systemName: "xmark.circle")
                        }
                    }) {
                        Button("Initialize VFS", action: {
                            mgr.vfsinit()
                        })
                        .disabled(!mgr.dsready || mgr.vfsready || mgr.vfsrunning || isdebugged())
                    }
                }
                
                // escape sandbox
                if selectedmethod == .sbx {
                    LabeledContent(content: {
                        if mgr.sbxready {
                            Image(systemName: "checkmark.circle")
                        } else if mgr.sbxrunning {
                            HStack {
                                Text("Running...")
                                ProgressView()
                            }
                        } else if mgr.sbxattempted && mgr.sbxfailed {
                            Image(systemName: "xmark.circle")
                        }
                    }) {
                        Button("Escape Sandbox", action: {
                            mgr.sbxescape()
                        })
                        .disabled(!mgr.dsready || mgr.sbxready || mgr.sbxrunning || isdebugged())
                    }
                }
            }
        } header: {
            HeaderLabel(text: "Kernel Read Write", icon: "externaldrive")
        } footer: {
            if isdebugged() {
                Text("Not available while a debugger is attached.")
            }
        }
    }
    
    private var RCSection: some View {
        Group {
            #if !DISABLE_REMOTECALL
            Section {
                // init remotecall
                LabeledContent(content: {
                    if mgr.rcready {
                        if mgr.sbProc?.isBroken == true {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundColor(.orange)
                        } else {
                            Image(systemName: "checkmark.circle")
                        }
                    } else if mgr.sceneTransitioning || mgr.rcrunning {
                        HStack {
                            Text(mgr.sceneTransitioning ? "Resuming…" : "Running...")
                            ProgressView()
                        }
                    } else if mgr.rcfailed {
                        Image(systemName: "xmark.circle")
                    }
                }) {
                    Button("Initialize RemoteCall", action: {
                        mgr.rcinit(process: "SpringBoard", migbypass: false) { success in
                            if success {
                                mgr.logmsg("rc init succeeded!")
                                let pid = mgr.rccall(name: "getpid")
                                mgr.logmsg("remote getpid() returned: \(pid)")
                            } else {
                                mgr.logmsg("rc init failed")
                                mgr.rcfailed = true
                            }
                        }
                    })
                    .disabled(!mgr.dsready || mgr.sceneTransitioning || isdebugged() || mgr.rcrunning || mgr.rcready)
                }
                
                // destroy remotecall
                if mgr.rcready {
                    Button("Destroy Remotecall", action: {
                        mgr.rcdestroy()
                    })
                }
            } header: {
                HeaderLabel(text: "RemoteCall", icon: "syringe")
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    if let error = mgr.rcLastError ?? mgr.sbProc?.lastError {
                        Text(LF("Error: %@", String(describing: error)))
                            .foregroundColor(.red)
                    }
                    if mgr.sbProc?.isBroken == true {
                        Text("This RemoteCall session is faulted and cannot be reused. Tap Respring, then Initialize RemoteCall again.")
                            .foregroundColor(.orange)
                            .fontWeight(.semibold)
                    }
                    if RemoteCall.isLiveContainerRuntime() && !RemoteCall.isLiveProcessRuntime() {
                        Text("RemoteCall needs a PAC-enabled LiveContainer launch context. The main exploit may still work when RemoteCall is unavailable.")
                    }
                    if isdebugged() {
                        Text("Not available when a debugger is attached.")
                    }
                    Text("RemoteCall is relatively unstable and may not work properly.")
                    if isIOS16() {
                        Text("iOS 16 tip: Open Control Center after tapping Initialize RemoteCall. This significantly improves the success rate and speed.")
                            .fontWeight(.semibold)
                            .foregroundColor(.orange)
                        Text("If initialization fails after about 2 minutes, respring, relaunch Lara, and try again.")
                            .fontWeight(.semibold)
                            .foregroundColor(.red)
                    }
                }
                .font(.footnote)
            }
            #endif
        }
    }
    
    private var ActionsSection: some View {
        Section(header: HeaderLabel(text: "Actions", icon: "wrench.and.screwdriver")) {
            Button("Respring", action: {
                mgr.respring()
            })
            
            Button("Panic!", action: {
                mgr.panic()
            })
            
            if isdebugged() {
                Button("Detach Debugger", action: {
                    exit(0)
                })
            }
        }
    }
    
    private var APNSection: some View {
        Section {
            Button {
                showAPNEditor = true
            } label: {
                Text("查看/编辑运营商 APN")
            }
            .disabled(apnBusy)
            Button {
                rebootSystemDevice()
            } label: {
                Text("重启系统").foregroundColor(.red)
            }
            .disabled(apnBusy)
            if !apnStatus.isEmpty {
                Text(apnStatus)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        } header: {
            HeaderLabel(text: "APN Enabler", icon: "antenna.radiowaves.left.and.right")
        } footer: {
            Text("自动完成内核读写、沙箱逃逸、修改 operator plist。")
                .font(.caption2)
        }
    }

    private func startAPN(ctwap: Bool) {
        startAPNConfig(ctwap ? APNEnabler.ctwapConfig : nil)
    }

    private func startAPNCustom(apn: String, username: String, password: String, includeAttach: Bool) {
        startAPNConfig(APNEnabler.APNConfig(apn: apn, username: username, password: password, includeAttach: includeAttach))
    }

    private func startAPNConfig(_ config: APNEnabler.APNConfig?) {
        guard !apnBusy else { return }
        apnBusy = true
        apnStatus = "准备中..."
        let runPatch = {
            let write: (String, Data) -> (Bool, String) = { path, data in
                self.mgr.lara_overwritefile(target: path, data: data)
            }
            DispatchQueue.global(qos: .userInitiated).async {
                let n = APNEnabler.enable(config: config, write: write) { line in
                    self.mgr.logmsg(line)
                }
                DispatchQueue.main.async {
                    self.apnBusy = false
                    if n > 0 {
                        self.apnUidPrepared = APNEnabler.prepareRebootPrivilege { line in
                            self.mgr.logmsg(line)
                        }
                    }
                    self.apnStatus = n > 0 ? "已修改 \(n) 个 plist。请点重启系统。" : "失败，请查看日志。"
                    // Release the socket mbuf carrier now that the patch is done:
                    // leaving it active makes the kernel panic in sbflush when
                    // this app is later killed or evicted while backgrounded.
                    self.mgr.teardownForLifecycle(reason: "apn-done", reinitAfter: false)
                }
            }
        }
        let ensureSBX = {
            if self.mgr.sbxready {
                runPatch()
            } else {
                self.mgr.sbxescape { ok in
                    if ok { runPatch() }
                    else { self.apnBusy = false; self.apnStatus = "沙箱逃逸失败" }
                }
            }
        }
        if self.mgr.dsready {
            ensureSBX()
        } else {
            self.mgr.run { ok in
                if ok { ensureSBX() }
                else { self.apnBusy = false; self.apnStatus = "内核读写初始化失败" }
            }
        }
    }

    private func rebootSystemDevice() {
        if !self.apnUidPrepared {
            guard self.mgr.dsready else { apnStatus = "先运行漏洞"; return }
            self.apnUidPrepared = APNEnabler.prepareRebootPrivilege { line in
                self.mgr.logmsg(line)
            }
            if !self.apnUidPrepared { apnStatus = "ucred 提权失败"; return }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            let r = apn_reboot_syscall(0)
            self.mgr.logmsg("reboot() returned \(r) errno=\(errno) \(String(cString: strerror(errno)))")
        }
    }

    private var DebugSection: some View {
        Group {
            if weonadebugbuild_pjbweouttahereexclamationmark {
                if mgr.dsready {
                    Section(header: HeaderLabel(text: "Debug Only", icon: "ant")) {
                        LabeledContent("kernel_base") {
                            Text(String(format: "0x%llx", mgr.kernbase))
                                .font(.system(.body, design: .monospaced))
                                .foregroundColor(.secondary)
                        }
                        LabeledContent("kernel_slide") {
                            Text(String(format: "0x%llx", mgr.kernslide))
                                .font(.system(.body, design: .monospaced))
                                .foregroundColor(.secondary)
                        }
                    }
                }
            }
        }
    }

}

// Separate observer so a new stdout line invalidates only the log section,
// not the whole Applying screen (and the other tab's retained views).
private struct InlineLogsView: View {
    @ObservedObject private var logger = globallogger
    @AppStorage("logsdisplaymode") private var selectedlogsdisplaymode: logsdisplaymode = .toolbar
    @AppStorage("loggerNoBS") private var loggernobs: Bool = true

    var body: some View {
        if true {
            Section {
                ScrollView {
                    if loggernobs {
                        let combined = logger.logs.joined(separator: "\n")
                        Text(combined)
                            .font(.system(size: 13, design: .monospaced))
                            .lineSpacing(1)
                            .textSelection(.enabled)
                            .onTapGesture {
                                UIPasteboard.general.string = combined
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            }
                    } else {
                        ForEach(Array(logger.logs.enumerated()), id: \.offset) { _, log in
                            Text(log)
                                .font(.system(size: 13, design: .monospaced))
                                .lineSpacing(1)
                                .textSelection(.enabled)
                                .onTapGesture {
                                    UIPasteboard.general.string = log
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                }
                        }
                    }
                }
                .frame(height: 250)

                Button("Copy All") {
                    UIPasteboard.general.string = logger.logs.joined(separator: "\n\n")
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                }

                Button("Clear") {
                    logger.clear()
                }
                .foregroundColor(.red)
            } header: {
                HeaderLabel(text: "Logs", icon: "terminal")
            }
        }
    }
}

#Preview {
    ContentView()
        .environmentObject(laramgr())
}


@_silgen_name("reboot")
private func apn_reboot_syscall(_ howto: Int32) -> Int32

private enum APNEnabler {
    static let fixedPaths: [String] = [
        "/var/mobile/Library/Carrier Bundles/Library/Preferences/com.apple.carrier_1.plist",
        "/var/mobile/Library/Carrier Bundles/Library/Preferences/com.apple.carrier_2.plist",
        "/var/mobile/Library/Carrier Bundles/Library/Preferences/com.apple.carrier.plist",
        "/var/mobile/Library/Carrier Bundles/Library/Preferences/com.apple.carrier.default.plist",
        "/var/mobile/Library/Preferences/com.apple.carrier_1.plist",
        "/var/mobile/Library/Preferences/com.apple.carrier_2.plist",
        "/var/mobile/Library/Preferences/com.apple.carrier.plist",
    ]
    static let overlayDir = "/var/mobile/Library/Carrier Bundles/Overlay"
    static let optionalKeys = [
        "RemoteCardProvisioningSettings",
        "PhoneNumberRegistrationGatewayAddress",
        "StatusBarImages",
        "StockSymboli",
        "CustomerServicePhoneNumber",
        "OTASoftwareUpdate",
        "CarrierBookmarks",
        "RoamingVoicemailPilotNumber",
        "CellularDataUsage",
        "ShowDialAssist",
        "VisualVoicemailServiceName",
        "SMSSettings",
        "MMS",
        "PushSettings",
        "VoicemailPilotNumber",
        "DerPriFileName",
        "CarrierEntitlements",
    ]

    static func prepareRebootPrivilege(log: (String) -> Void) -> Bool {
        let proc = ds_get_our_proc()
        let procRo = proc != 0 ? ds_kread64(proc + UInt64(off_proc_p_proc_ro)) : 0
        let computed = procRo != 0 ? ds_kread64(procRo + UInt64(off_proc_ro_p_ucred)) : 0
        let fromCtx = ds_get_our_ucred()
        log("reboot: proc=0x\(String(proc, radix: 16)) procRo=0x\(String(procRo, radix: 16)) ucred=0x\(String(computed, radix: 16)) ctxUcred=0x\(String(fromCtx, radix: 16))")
        let ucred = fromCtx != 0 ? fromCtx : computed
        guard ucred != 0 else { log("reboot: no ucred"); return false }
        let q0 = ds_kread64(ucred)
        let q1 = ds_kread64(ucred + 8)
        let q2 = ds_kread64(ucred + 0x10)
        log("reboot: q0=0x\(String(q0, radix: 16)) q1=0x\(String(q1, radix: 16)) q2=0x\(String(q2, radix: 16))")
        // struct ucred: cr_ref(u32@0) uid(4) gid(8) ruid(c) rgid(10) svuid(14)
        // svgid(18) ngroups(1c) ...  uid of a sandboxed app is 501 (0x1f5).
        if (q0 >> 32) != 501 || (q1 & 0xffffffff) != 501 {
            log("reboot: ucred pattern mismatch")
            return false
        }
        for off in stride(from: 4, through: 0x18, by: 4) {
            ds_kwrite32(ucred + UInt64(off), 0)
        }
        let v0 = ds_kread64(ucred)
        let v1 = ds_kread64(ucred + 8)
        log("reboot: uid cleared q0=0x\(String(v0, radix: 16)) q1=0x\(String(v1, radix: 16))")
        return (v0 >> 32) == 0 && (v0 & 0xffffffff) != 0
    }

    struct CarrierSuggestion {
        let text: String
        let apn: String
        let username: String
        let password: String
    }

    private static func operatorNameFor(_ mccmnc: String) -> String {
        if mccmnc.hasPrefix("460") {
            let mnc = String(mccmnc.dropFirst(3))
            if ["00","02","04","07","08"].contains(mnc) { return "中国移动" }
            if ["01","06","09"].contains(mnc) { return "中国联通" }
            if ["03","05","11","12"].contains(mnc) { return "中国电信" }
        }
        return ""
    }

    private static func suggestionFor(name: String, mccmnc: String) -> (apn: String, user: String, pass: String) {
        if name.contains("电信") || name.contains("Telecom") || ["46003","46005","46011","46012"].contains(mccmnc) {
            return ("ctnet", "ctnet@mycdma.cn", "vnet.mobi")
        }
        if name.contains("移动") || name.contains("Mobile") || ["46000","46002","46004","46007","46008"].contains(mccmnc) {
            return ("cmnet", "", "")
        }
        if name.contains("联通") || name.contains("Unicom") || ["46001","46006","46009"].contains(mccmnc) {
            return ("3gnet", "", "")
        }
        return ("", "", "")
    }

    private static func carrierInfoFromPrefs() -> (name: String, mccmnc: String)? {
        let paths = [
            "/var/mobile/Library/Carrier Bundles/Library/Preferences/com.apple.carrier_1.plist",
            "/var/mobile/Library/Preferences/com.apple.carrier_1.plist",
            "/var/mobile/Library/Carrier Bundles/Library/Preferences/com.apple.carrier.plist",
            "/var/mobile/Library/Carrier Bundles/Library/Preferences/com.apple.carrier.default.plist",
        ]
        for p in paths {
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: p)),
                  let d = parseDict(data) else { continue }
            let cn = d["CarrierName"] as? String ?? ""
            var mc = ""
            if let arr = d["SupportedSIMs"] as? NSArray {
                for x in arr {
                    if let s = x as? String, !s.isEmpty { mc = s; break }
                }
            }
            if cn.isEmpty && mc.isEmpty { continue }
            return (cn, mc)
        }
        return nil
    }

    private static func carrierInfoFromFiles() -> [(name: String, mccmnc: String)] {
        var out: [(String, String)] = []
        if let names = try? FileManager.default.contentsOfDirectory(atPath: overlayDir) {
            for n in names where n.hasPrefix("device+carrier+") && n.hasSuffix(".plist") {
                let p = overlayDir + "/" + n
                guard let data = try? Data(contentsOf: URL(fileURLWithPath: p)),
                      let d = parseDict(data) else { continue }
                let cn = d["CarrierName"] as? String ?? ""
                let parts = n.split(separator: "+")
                let mccmnc = parts.count > 2 ? String(parts[2]) : ""
                out.append((cn, mccmnc))
            }
        }
        return out
    }

    static func detectCarrier() -> CarrierSuggestion {
        var detected: [String] = []
        var apn = ""
        var user = ""
        var pass = ""
        var entries: [(name: String, mccmnc: String)] = []
        let info = CTTelephonyNetworkInfo()
        if let providers = info.serviceSubscriberCellularProviders {
            for (_, c) in providers {
                let nm = c.carrierName ?? ""
                let mcc = c.mobileCountryCode ?? ""
                let mnc = c.mobileNetworkCode ?? ""
                // iOS 27 sometimes returns the placeholder 65535 / "--".
                if mcc.isEmpty || mcc == "65535" || mnc.isEmpty || mnc == "65535" { continue }
                entries.append((nm == "--" ? "" : nm, mcc + mnc))
            }
        }
        if entries.isEmpty, let p = carrierInfoFromPrefs() {
            entries = [p]
        }
        if entries.isEmpty {
            entries = carrierInfoFromFiles().reduce(into: [(name: String, mccmnc: String)]()) { acc, e in
                if !acc.contains(where: { $0.name == e.name && $0.mccmnc == e.mccmnc }) { acc.append(e) }
            }
        }
        for e in entries {
            var disp = e.name
            if disp.isEmpty { disp = operatorNameFor(e.mccmnc) }
            let label = disp.isEmpty ? e.mccmnc : "\(disp) (\(e.mccmnc))"
            if !detected.contains(label) { detected.append(label) }
            if apn.isEmpty {
                let sug = suggestionFor(name: e.name, mccmnc: e.mccmnc)
                apn = sug.apn; user = sug.user; pass = sug.pass
            }
        }
        if detected.isEmpty {
            return CarrierSuggestion(text: "未检测到运营商", apn: "", username: "", password: "")
        }
        var s = "检测到: " + detected.joined(separator: " / ")
        if !apn.isEmpty { s += "\n推荐 APN: \(apn) 用户: \(user) 密码: \(pass)" }
        return CarrierSuggestion(text: s, apn: apn, username: user, password: pass)
    }

    struct APNConfig {
        let apn: String
        let username: String
        let password: String
        let includeAttach: Bool
    }
    static let ctwapConfig = APNConfig(apn: "ctwap", username: "ctwap@mycdma.cn", password: "vnet.mobi", includeAttach: true)

    static func enable(config: APNConfig?, write: (String, Data) -> (Bool, String), log: (String) -> Void) -> Int {
        var targets = fixedPaths
        if let names = try? FileManager.default.contentsOfDirectory(atPath: overlayDir) {
            for n in names where n.hasSuffix(".plist") {
                targets.append(overlayDir + "/" + n)
            }
        }
        var patched = 0
        for path in targets {
            if patch(path: path, config: config, write: write, log: log) { patched += 1 }
        }
        log("APN enabler done: patched=\(patched)")
        return patched
    }

    static func currentAPNSummary() -> String {
        var lines: [String] = []
        var targets = fixedPaths
        if let names = try? FileManager.default.contentsOfDirectory(atPath: overlayDir) {
            for n in names where n.hasSuffix(".plist") { targets.append(overlayDir + "/" + n) }
        }
        for path in targets {
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
                  let dict = parseDict(data) else { continue }
            let name = URL(fileURLWithPath: path).lastPathComponent
            var items: [String] = []
            if let apns = dict["apns"] as? NSArray {
                for item in apns {
                    guard let d = item as? NSDictionary else { continue }
                    if let cfg = d["configuration"] as? NSArray {
                        for c in cfg {
                            guard let cd = c as? NSDictionary, let a = cd["apn"] as? String else { continue }
                            let u = cd["username"] as? String ?? ""
                            let tm = (cd["type-mask"] as? NSNumber)?.uint64Value ?? 0
                            items.append("\(a) [\(u)] mask=0x\(String(tm, radix: 16))")
                        }
                    } else if let a = d["apn"] as? String {
                        items.append(a)
                    }
                }
            }
            var attach = "-"
            if let att = dict["AttachAPN"] as? NSDictionary,
               let a3 = att["3GPP"] as? NSDictionary,
               let ap = a3["apn"] as? String { attach = ap }
            let body = items.isEmpty ? "无 apns" : items.joined(separator: ", ")
            let cname = dict["CarrierName"] as? String ?? ""
            lines.append("\(name) \(cname.isEmpty ? "" : "[\(cname)]")\n  \(body)\n  attach: \(attach)")
        }
        return lines.isEmpty ? "未找到 carrier plist" : lines.joined(separator: "\n")
    }

    struct CarrierFileInfo: Identifiable {
        let id = UUID()
        let path: String
        let name: String
        let carrierName: String
    }
    static func carrierFiles() -> [CarrierFileInfo] {
        var files: [CarrierFileInfo] = []
        if let names = try? FileManager.default.contentsOfDirectory(atPath: overlayDir) {
            for n in names.sorted() where n.hasPrefix("device+carrier+") && n.hasSuffix(".plist") {
                let p = overlayDir + "/" + n
                var cn = ""
                if let data = try? Data(contentsOf: URL(fileURLWithPath: p)), let d = parseDict(data) {
                    cn = d["CarrierName"] as? String ?? ""
                }
                files.append(CarrierFileInfo(path: p, name: n, carrierName: cn))
            }
        }
        for p in fixedPaths {
            guard FileManager.default.fileExists(atPath: p) else { continue }
            var cn = ""
            if let data = try? Data(contentsOf: URL(fileURLWithPath: p)), let d = parseDict(data) {
                cn = d["CarrierName"] as? String ?? ""
            }
            files.append(CarrierFileInfo(path: p, name: URL(fileURLWithPath: p).lastPathComponent, carrierName: cn))
        }
        return files
    }

    static func loadDict(_ path: String) -> NSMutableDictionary? {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else { return nil }
        return parseDict(data)
    }

    static func writeDict(_ dict: NSMutableDictionary, path: String,
                          write: (String, Data) -> (Bool, String), log: (String) -> Void) -> Bool {
        let name = URL(fileURLWithPath: path).lastPathComponent
        guard let targetSize = fileSize(path), targetSize > 0 else { return false }
        guard var out = try? PropertyListSerialization.data(fromPropertyList: dict, format: .binary, options: 0) else {
            log("serialize failed \(name)"); return false
        }
        if out.count > targetSize {
            for key in optionalKeys {
                if out.count <= targetSize { break }
                guard dict[key] != nil else { continue }
                dict.removeObject(forKey: key)
                if let again = try? PropertyListSerialization.data(fromPropertyList: dict, format: .binary, options: 0) { out = again } else { break }
            }
            log("\(name): trimmed -> \(out.count)/\(targetSize)")
        }
        guard let padded = padBinaryPlist(out, targetSize) else {
            log("\(name): cannot grow plist \(out.count) to \(targetSize)"); return false
        }
        let (ok, msg) = write(path, padded)
        if !ok { log("\(name): write failed: \(msg)"); return false }
        guard let back = try? Data(contentsOf: URL(fileURLWithPath: path)), parseDict(back) != nil else {
            log("\(name): verify failed"); return false
        }
        log("saved \(name)")
        return true
    }

    private static func fileSize(_ path: String) -> Int? {
        var st = stat()
        let r = path.withCString { stat($0, &st) }
        return r == 0 ? Int(st.st_size) : nil
    }

    private static func parseDict(_ data: Data) -> NSMutableDictionary? {
        guard let obj = try? PropertyListSerialization.propertyList(
            from: data, options: [.mutableContainersAndLeaves], format: nil) else { return nil }
        return obj as? NSMutableDictionary
    }

    private static func applyApnAll(_ dict: NSMutableDictionary, apn: String, username: String, password: String, includeAttach: Bool, log: (String) -> Void) {
        var changed = 0
        func setApn(_ entry: NSMutableDictionary) {
            entry["apn"] = apn
            entry["username"] = username
            entry["password"] = password
        }
        func isDataEntry(_ entry: NSMutableDictionary) -> Bool {
            guard let tm = entry["type-mask"] as? NSNumber else { return false }
            let mask = tm.uint64Value
            if (mask & (UInt64(1) << 17)) != 0 ||
               (mask & (UInt64(1) << 18)) != 0 ||
               (mask & (UInt64(1) << 20)) != 0 { return false }
            return (mask & (UInt64(1) << 0)) != 0 ||
                   (mask & (UInt64(1) << 2)) != 0 ||
                   (mask & (UInt64(1) << 4)) != 0
        }
        if let apns = dict["apns"] as? NSArray {
            for item in apns {
                guard let itemDict = item as? NSMutableDictionary else { continue }
                if let configs = itemDict["configuration"] as? NSArray {
                    for c in configs {
                        guard let cd = c as? NSMutableDictionary, isDataEntry(cd) else { continue }
                        setApn(cd)
                        changed += 1
                    }
                } else if isDataEntry(itemDict) {
                    setApn(itemDict)
                    changed += 1
                }
            }
        }
        if includeAttach {
            if let attach = dict["AttachAPN"] as? NSMutableDictionary {
                for key in ["3GPP", "3GPP2"] {
                    if let d = attach[key] as? NSMutableDictionary {
                        setApn(d)
                        changed += 1
                    } else {
                        let d = NSMutableDictionary()
                        setApn(d)
                        attach[key] = d
                        changed += 1
                    }
                }
            } else {
                let attach = NSMutableDictionary()
                for key in ["3GPP", "3GPP2"] {
                    let d = NSMutableDictionary()
                    setApn(d)
                    attach[key] = d
                    changed += 1
                }
                dict["AttachAPN"] = attach
            }
        }
        log("apn preset \(apn) applied to \(changed) entries")
    }

    private static func patch(path: String, config: APNConfig?, write: (String, Data) -> (Bool, String), log: (String) -> Void) -> Bool {
        let fm = FileManager.default
        guard fm.fileExists(atPath: path) else { return false }
        guard let targetSize = fileSize(path), targetSize > 0 else { return false }
        guard var data = try? Data(contentsOf: URL(fileURLWithPath: path)) else {
            log("read failed \(path)")
            return false
        }
        let name = URL(fileURLWithPath: path).lastPathComponent
        guard let dict = parseDict(data) else {
            let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first
            let origPath = docs?.appendingPathComponent("orig_" + name)
            if let op = origPath, let od = try? Data(contentsOf: op), let odict = parseDict(od) {
                log("\(name): current plist invalid, using backup orig")
                _ = od
                return patchWith(dict: odict, path: path, targetSize: targetSize, name: name,
                                  config: config, write: write, log: log)
            }
            log("not a plist dictionary and no backup: \(name)")
            return false
        }
        if let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first {
            let origPath = docs.appendingPathComponent("orig_" + name)
            if !fm.fileExists(atPath: origPath.path) {
                try? data.write(to: origPath)
            }
        }
        return patchWith(dict: dict, path: path, targetSize: targetSize, name: name,
                         config: config, write: write, log: log)
    }

    private static func patchWith(dict: NSMutableDictionary, path: String, targetSize: Int,
                                  name: String, config: APNConfig?,
                                  write: (String, Data) -> (Bool, String), log: (String) -> Void) -> Bool {
        dict["AllowEDGEEditing"] = true
        dict["AllowAttachAPNEditing"] = true
        dict.removeObject(forKey: "MyAccountURLTitle")
        dict.removeObject(forKey: "MyAccountURL")
        dict.removeObject(forKey: "CarrierBookmarks")
        if let c = config {
            applyApnAll(dict, apn: c.apn, username: c.username, password: c.password, includeAttach: c.includeAttach, log: log)
        }
        guard var out = try? PropertyListSerialization.data(
            fromPropertyList: dict, format: .binary, options: 0) else {
            log("serialize failed \(name)")
            return false
        }
        if out.count > targetSize {
            var removed: [String] = []
            for key in optionalKeys {
                if out.count <= targetSize { break }
                guard dict[key] != nil else { continue }
                dict.removeObject(forKey: key)
                removed.append(key)
                if let again = try? PropertyListSerialization.data(
                    fromPropertyList: dict, format: .binary, options: 0) { out = again } else { break }
            }
            log("\(name): trimmed \(removed) -> \(out.count)/\(targetSize)")
        }
        guard let padded = padBinaryPlist(out, targetSize) else {
            log("\(name): cannot grow plist \(out.count) to \(targetSize)")
            return false
        }
        let (ok, msg) = write(path, padded)
        guard ok else {
            log("\(name): write failed: \(msg)")
            return false
        }
        guard let back = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let bd = parseDict(back),
              (bd["AllowEDGEEditing"] as? Bool) == true,
              (bd["AllowAttachAPNEditing"] as? Bool) == true else {
            log("\(name): verify failed")
            return false
        }
        log("patched \(name): verify=1")
        return true
    }

    static func padBinaryPlist(_ input: Data, _ target: Int) -> Data? {
        guard input.count >= 40, input.count <= target else { return nil }
        if input.count == target { return input }
        let b = [UInt8](input)
        let tr = b.count - 32
        let offIntSize = Int(b[tr + 6])
        let objRefSize = Int(b[tr + 7])
        guard (1...8).contains(offIntSize), (1...8).contains(objRefSize) else { return nil }
        func readBE(_ off: Int, _ n: Int) -> UInt64 {
            var v: UInt64 = 0
            for i in 0..<n { v = (v << 8) | UInt64(b[off + i]) }
            return v
        }
        let numObjects = readBE(tr + 8, 8)
        let offTableOff = readBE(tr + 24, 8)
        guard offTableOff + numObjects * UInt64(offIntSize) + 32 == UInt64(b.count) else { return nil }
        let delta = target - b.count
        guard delta >= offIntSize + 1 else { return nil }
        let objSize = delta - offIntSize
        guard objSize > 0 else { return nil }
        if offIntSize < 8 {
            let limit = UInt64(1) << UInt64(8 * offIntSize)
            if offTableOff + UInt64(objSize) >= limit { return nil }
        }
        var dummy = [UInt8](repeating: 0, count: objSize)
        var built = false
        if objSize <= 15 {
            dummy[0] = UInt8(0x50 | (objSize - 1))
            if objSize > 1 { for i in 1..<objSize { dummy[i] = 0x41 } }
            built = true
        } else {
            let ks = [1, 2, 4, 8]
            for (i, k) in ks.enumerated() {
                if objSize < 2 + k { continue }
                let cnt = objSize - 2 - k
                if k < 8 && UInt64(cnt) >= (UInt64(1) << UInt64(8 * k)) { continue }
                dummy[0] = 0x5F
                dummy[1] = UInt8(0x10 | i)
                var c = UInt64(cnt)
                for j in 0..<k { dummy[2 + k - 1 - j] = UInt8(c & 0xff); c >>= 8 }
                if cnt > 0 { for j in 0..<cnt { dummy[2 + k + j] = 0x41 } }
                built = true
                break
            }
        }
        guard built else { return nil }
        var out = Data()
        out.reserveCapacity(target)
        out.append(contentsOf: b[0..<Int(offTableOff)])
        out.append(contentsOf: dummy)
        out.append(contentsOf: b[Int(offTableOff)..<(Int(offTableOff) + Int(numObjects) * offIntSize)])
        var offBytes = [UInt8](repeating: 0, count: offIntSize)
        var v = offTableOff
        for j in 0..<offIntSize { offBytes[offIntSize - 1 - j] = UInt8(v & 0xff); v >>= 8 }
        out.append(contentsOf: offBytes)
        var trailer = Array(b[tr..<(tr + 32)])
        func writeBE(_ arr: inout [UInt8], _ at: Int, _ val: UInt64, _ n: Int) {
            var x = val
            for j in 0..<n { arr[at + n - 1 - j] = UInt8(x & 0xff); x >>= 8 }
        }
        writeBE(&trailer, 8, numObjects + 1, 8)
        writeBE(&trailer, 24, offTableOff + UInt64(objSize), 8)
        out.append(contentsOf: trailer)
        return out.count == target ? out : nil
    }
}


private struct APNEditorView: View {
    let onApply: (String, String, String, Bool) -> Void
    let onClose: () -> Void
    @State private var apn: String = ""
    @State private var username: String = ""
    @State private var password: String = ""
    @State private var includeAttach: Bool = true
    @State private var summary: String = "读取中..."
    @State private var carrierText: String = "检测中..."

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("运营商检测")) {
                    Text(carrierText)
                        .font(.caption)
                        .textSelection(.enabled)
                }
                Section(header: Text("当前 APN 设置")) {
                    ScrollView {
                        Text(summary)
                            .font(.system(size: 11, design: .monospaced))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                    .frame(maxHeight: 240)
                }
                Section(header: Text("自定义修改 APN")) {
                    TextField("APN", text: $apn)
                        .autocapitalization(.none)
                    TextField("用户名", text: $username)
                        .autocapitalization(.none)
                    TextField("密码", text: $password)
                        .autocapitalization(.none)
                    Toggle("同时改写 AttachAPN (3GPP/3GPP2)", isOn: $includeAttach)
                }
                Section {
                    Button("应用 APN 修改") {
                        onApply(apn, username, password, includeAttach)
                    }
                    .disabled(apn.isEmpty)
                }
            }
            .navigationTitle("APN 设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { onClose() }
                }
            }
            .onAppear {
                summary = APNEnabler.currentAPNSummary()
                let det = APNEnabler.detectCarrier()
                carrierText = det.text
                if apn.isEmpty {
                    apn = det.apn
                    username = det.username
                    password = det.password
                }
            }
        }
    }
}

private struct APNEntryItem: Identifiable {
    let id = UUID()
    let path: [Int]
    let label: String
    let mask: UInt64
    var apn: String
    var username: String
    var password: String
}

private struct AttachField {
    var apn: String = ""
    var username: String = ""
    var password: String = ""
}

private struct CarrierFileGroup: Identifiable {
    let id = UUID()
    let title: String
    let detail: String
    let files: [APNEnabler.CarrierFileInfo]
}

private struct CarrierDirectoryView: View {
    @EnvironmentObject private var mgr: laramgr
    let onClose: () -> Void
    @State private var groups: [CarrierFileGroup] = []

    private func shortName(_ n: String) -> String {
        var s = n
        if s.hasPrefix("device+carrier+") { s = String(s.dropFirst("device+carrier+".count)) }
        if s.hasSuffix(".plist") { s = String(s.dropLast(6)) }
        return s
    }

    private func buildGroups(_ files: [APNEnabler.CarrierFileInfo]) {
        var current: [APNEnabler.CarrierFileInfo] = []
        var overlayGroups: [String: [APNEnabler.CarrierFileInfo]] = [:]
        var order: [String] = []
        var defaults: [APNEnabler.CarrierFileInfo] = []
        for f in files {
            if !f.path.contains("/Overlay/") {
                current.append(f)
            } else if f.name.contains("Default.bundle") {
                defaults.append(f)
            } else {
                let parts = f.name.split(separator: "+")
                let mccmnc = parts.count > 2 ? String(parts[2]) : ""
                var opName = f.carrierName
                if opName.isEmpty { opName = mccmnc.isEmpty ? "其他" : mccmnc }
                let key = opName + (mccmnc.isEmpty ? "" : " (\(mccmnc))")
                if overlayGroups[key] == nil { order.append(key) }
                overlayGroups[key, default: []].append(f)
            }
        }
        var g: [CarrierFileGroup] = []
        if !current.isEmpty {
            g.append(CarrierFileGroup(title: "当前生效配置",
                detail: "Library/Carrier Bundles/Library/Preferences 下的当前 SIM 配置（carrier_1 是符号链接，指向目前生效的运营商文件）",
                files: current))
        }
        for key in order {
            g.append(CarrierFileGroup(title: key,
                detail: "该运营商的 Overlay 配置（device+carrier），开机时由 CommCenter 载入，改完重启生效",
                files: overlayGroups[key] ?? []))
        }
        if !defaults.isEmpty {
            g.append(CarrierFileGroup(title: "默认模板",
                detail: "Default.bundle 兜底模板：SIM 无匹配运营商配置时使用",
                files: defaults))
        }
        groups = g
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(groups) { grp in
                    Section {
                        ForEach(grp.files) { f in
                            NavigationLink {
                                CarrierFileEditorView(file: f)
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(shortName(f.name)).font(.footnote).lineLimit(1)
                                    if !f.carrierName.isEmpty {
                                        Text(f.carrierName).font(.caption2).foregroundColor(.secondary)
                                    }
                                }
                            }
                        }
                    } header: {
                        Text(grp.title)
                    } footer: {
                        Text(grp.detail).font(.caption2)
                    }
                }
            }
            .navigationTitle("运营商配置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { onClose() }
                }
            }
            .onAppear { buildGroups(APNEnabler.carrierFiles()) }
        }
    }
}

private struct CarrierFileEditorView: View {
    @EnvironmentObject private var mgr: laramgr
    let file: APNEnabler.CarrierFileInfo
    @State private var entries: [APNEntryItem] = []
    @State private var attach3GPP = AttachField()
    @State private var attach3GPP2 = AttachField()
    @State private var allowEdge: Bool = false
    @State private var allowAttach: Bool = false
    @State private var loaded = false
    @State private var busy = false
    @State private var status: String = ""

    var body: some View {
        Form {
            Section(header: Text("文件")) {
                Text(file.name).font(.caption)
                if !file.carrierName.isEmpty {
                    Text(file.carrierName).font(.caption).foregroundColor(.secondary)
                }
            }
            Section(header: Text("APN 权限")) {
                Toggle("AllowEDGEEditing", isOn: $allowEdge)
                Toggle("AllowAttachAPNEditing", isOn: $allowAttach)
            }
            Section(header: Text("APN 条目")) {
                if entries.isEmpty { Text("无 apns 条目").font(.caption) }
                ForEach(entries.indices, id: \.self) { i in
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(entries[i].label)  mask=0x\(String(entries[i].mask, radix: 16))")
                            .font(.caption).foregroundColor(.secondary)
                        TextField("APN", text: $entries[i].apn)
                            .autocapitalization(.none)
                            .font(.system(.body, design: .monospaced))
                        TextField("用户名", text: $entries[i].username)
                            .autocapitalization(.none)
                        TextField("密码", text: $entries[i].password)
                            .autocapitalization(.none)
                    }
                }
            }
            Section(header: Text("AttachAPN")) {
                Text("3GPP").font(.caption).foregroundColor(.secondary)
                TextField("APN", text: $attach3GPP.apn).autocapitalization(.none)
                TextField("用户名", text: $attach3GPP.username).autocapitalization(.none)
                TextField("密码", text: $attach3GPP.password).autocapitalization(.none)
                Text("3GPP2").font(.caption).foregroundColor(.secondary)
                TextField("APN", text: $attach3GPP2.apn).autocapitalization(.none)
                TextField("用户名", text: $attach3GPP2.username).autocapitalization(.none)
                TextField("密码", text: $attach3GPP2.password).autocapitalization(.none)
            }
            Section {
                Button("保存并写入此文件") { save() }
                    .disabled(busy)
                if !status.isEmpty {
                    Text(status).font(.caption).foregroundColor(.secondary)
                }
            }
        }
        .navigationTitle("APN 编辑")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: load)
    }

    private func typeLabel(_ mask: UInt64) -> String {
        var parts: [String] = []
        if mask & 1 != 0 { parts.append("default") }
        if mask & (1 << 2) != 0 { parts.append("mms") }
        if mask & (1 << 4) != 0 { parts.append("dun") }
        if mask & (1 << 17) != 0 { parts.append("ims") }
        if mask & (1 << 18) != 0 { parts.append("sos") }
        if mask & (1 << 20) != 0 { parts.append("xcap") }
        return parts.isEmpty ? "other" : parts.joined(separator: "+")
    }

    private func makeEntry(path: [Int], dict: NSDictionary) -> APNEntryItem {
        let mask = (dict["type-mask"] as? NSNumber)?.uint64Value ?? 0
        return APNEntryItem(path: path, label: typeLabel(mask), mask: mask,
            apn: dict["apn"] as? String ?? "",
            username: dict["username"] as? String ?? "",
            password: dict["password"] as? String ?? "")
    }

    private func readAttach(_ d: NSDictionary?) -> AttachField {
        guard let d = d else { return AttachField() }
        return AttachField(apn: d["apn"] as? String ?? "",
                           username: d["username"] as? String ?? "",
                           password: d["password"] as? String ?? "")
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        guard let d = APNEnabler.loadDict(file.path) else {
            status = "读取失败"; return
        }
        if let apns = d["apns"] as? NSArray {
            for (i, itemAny) in apns.enumerated() {
                guard let item = itemAny as? NSDictionary else { continue }
                if let cfg = item["configuration"] as? NSArray {
                    for (j, cAny) in cfg.enumerated() {
                        if let cd = cAny as? NSDictionary {
                            entries.append(makeEntry(path: [i, j], dict: cd))
                        }
                    }
                } else {
                    entries.append(makeEntry(path: [i], dict: item))
                }
            }
        }
        if let att = d["AttachAPN"] as? NSDictionary {
            attach3GPP = readAttach(att["3GPP"] as? NSDictionary)
            attach3GPP2 = readAttach(att["3GPP2"] as? NSDictionary)
        }
        allowEdge = (d["AllowEDGEEditing"] as? Bool) ?? false
        allowAttach = (d["AllowAttachAPNEditing"] as? Bool) ?? false
    }

    private func save() {
        guard !busy else { return }
        busy = true
        status = "准备中..."
        guard let d = APNEnabler.loadDict(file.path) else {
            busy = false; status = "读取失败"; return
        }
        if let apns = d["apns"] as? NSArray {
            for e in entries {
                if e.path.count == 2 {
                    if let item = apns[e.path[0]] as? NSDictionary,
                       let cfg = item["configuration"] as? NSArray,
                       let cd = cfg[e.path[1]] as? NSMutableDictionary {
                        cd["apn"] = e.apn; cd["username"] = e.username; cd["password"] = e.password
                    }
                } else if let cd = apns[e.path[0]] as? NSMutableDictionary {
                    cd["apn"] = e.apn; cd["username"] = e.username; cd["password"] = e.password
                }
            }
        }
        var att = d["AttachAPN"] as? NSMutableDictionary
        if att == nil { att = NSMutableDictionary(); d["AttachAPN"] = att }
        if let att = att {
            for (key, f) in [("3GPP", attach3GPP), ("3GPP2", attach3GPP2)] {
                var sub = att[key] as? NSMutableDictionary
                if sub == nil { sub = NSMutableDictionary(); att[key] = sub }
                if let sub = sub {
                    sub["apn"] = f.apn; sub["username"] = f.username; sub["password"] = f.password
                }
            }
        }
        d["AllowEDGEEditing"] = allowEdge
        d["AllowAttachAPNEditing"] = allowAttach

        let doWrite: () -> Void = {
            let write: (String, Data) -> (Bool, String) = { p, data in
                self.mgr.lara_overwritefile(target: p, data: data)
            }
            let ok = APNEnabler.writeDict(d, path: self.file.path, write: write) { line in
                self.mgr.logmsg(line)
            }
            DispatchQueue.main.async {
                self.busy = false
                self.status = ok ? "已保存，重启生效" : "保存失败，看日志"
            }
        }
        let ensureSBX: () -> Void = {
            if self.mgr.sbxready && self.mgr.vfsready {
                doWrite()
            } else {
                let afterVFS = {
                    if self.mgr.sbxready {
                        doWrite()
                    } else {
                        self.mgr.sbxescape { ok in
                            if ok { doWrite() } else {
                                DispatchQueue.main.async { self.busy = false; self.status = "沙箱逃逸失败" }
                            }
                        }
                    }
                }
                if self.mgr.vfsready { afterVFS() } else { self.mgr.vfsinit { _ in afterVFS() } }
            }
        }
        if self.mgr.dsready {
            ensureSBX()
        } else {
            self.mgr.run { ok in
                if ok { ensureSBX() } else {
                    DispatchQueue.main.async { self.busy = false; self.status = "内核读写初始化失败" }
                }
            }
        }
    }
}
