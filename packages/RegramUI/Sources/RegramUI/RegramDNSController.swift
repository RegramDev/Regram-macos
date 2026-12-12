import Cocoa
import InputDataUI
import RegramCore
import RegramServices
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramTheme

private struct RegramDNSFamilyResult: Equatable {
    let family: Int
    var addresses: [String] = []
    var milliseconds: Double?
}

private struct RegramDNSState: Equatable {
    var host: String
    var running = false
    var results: [RegramDNSFamilyResult] = []
    var inputSync: Int = 0
}

public func RegramDNSController(context: any AccountContextProtocol, policy: RegramNetworkPolicy? = nil, focusSetting: String? = nil) -> ViewController {
    let policy = policy ?? RegramNetworkPolicy(settings: RegramPreferences.shared.settings(accountId: context.peerId.toInt64()))
    let proxy = context.account.network.context.apiEnvironment.socksProxySettings
    let initial = RegramDNSState(host: proxy?.ip ?? "telegram.org")
    let route = proxy == nil ? "Diagnostics.Route.Direct" : proxy?.webProxy == true ? "Diagnostics.Route.Web" : proxy?.secret == nil ? "Diagnostics.Route.SOCKS5" : "Diagnostics.Route.MTProto"
    let stateBox = Atomic(value: initial)
    let promise = ValuePromise(initial, ignoreRepeated: true)
    let request = MetaDisposable()
    var generation = UUID()
    func update(_ transform: (inout RegramDNSState) -> Void) {
        promise.set(stateBox.modify { state in var copy = state; transform(&copy); return copy })
    }
    func cancel() {
        generation = UUID()
        request.set(nil)
        update {
            if $0.running { $0.inputSync += 1 }
            $0.running = false
        }
    }
    func start() {
        cancel()
        let token = UUID()
        generation = token
        let host = stateBox.with { $0.host.trimmingCharacters(in: .whitespacesAndNewlines) }
        update {
            $0.results = []
            $0.running = true
        }
        let requests = DisposableSet()
        request.set(requests)
        for family in [4, 6] {
            func finish(_ result: RegramDNSFamilyResult) {
                guard generation == token else { return }
                update { state in
                    state.results.removeAll { $0.family == family }
                    state.results.append(result)
                    state.results.sort { $0.family < $1.family }
                    let done = state.results.count >= 2
                    if done && state.running { state.inputSync += 1 }
                    state.running = !done
                }
            }
            requests.add((RegramDNSDiagnostics.resolve(domain: host, ipv6: family == 6, mode: policy.dnsMode, endpoint: policy.endpoint) |> deliverOnMainQueue).start(next: { result in
                finish(RegramDNSFamilyResult(family: family, addresses: result.addresses, milliseconds: result.elapsed * 1000))
            }, error: { _ in
                finish(RegramDNSFamilyResult(family: family))
            }))
        }
    }

    let host = RegramLoomPageControllerHost()
    let signal = combineLatest(promise.get(), appearanceSignal) |> map { state, _ -> (page: RegramLoomDeclarativePage, form: RegramLoomFormState) in
        let page = RegramLoomDeclarativePage()
        page.section(id: "connection", header: regramString("Diagnostics.Connection.Title")) { rows in
            rows.append(page.valueRow(id: "dnsDiagnostics.mode", title: regramString("NetworkPolicy.DNSMode"), value: regramString(policy.dnsMode.titleKey)))
            if policy.dnsMode == .custom {
                rows.append(page.valueRow(id: "dnsDiagnostics.endpoint", title: regramString("NetworkPolicy.Endpoint"), value: policy.endpoint))
            }
            rows.append(page.valueRow(id: "dnsDiagnostics.route", title: regramString("Diagnostics.Connection.Title"), value: regramString(route)))
            rows.append(page.valueRow(id: "dnsDiagnostics.ipPolicy", title: regramString("NetworkPolicy.IP"), value: regramString(policy.ipVersion.titleKey)))
        }
        let canStart = !state.host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && (policy.dnsMode != .custom || RegramNetworkPolicy.validEndpoint(policy.endpoint))
        page.section(id: "query", footer: regramString("DNSDiagnostics.Notice")) { rows in
            if state.running {
                rows.append(page.valueRow(id: "dnsDiagnostics.host", title: regramString("DNSDiagnostics.Host"), value: state.host, enabled: false))
            } else {
                rows.append(page.inputRow(id: "dnsDiagnostics.host", text: state.host, label: regramString("DNSDiagnostics.Host"), limit: 253, onChange: { value in
                    update { if !$0.running { $0.host = value } }
                }, onSubmit: {
                    if !stateBox.with({ $0.running }) && canStart { start() }
                }))
            }
            rows.append(page.actionRow(id: "dnsDiagnostics.start", title: regramString(state.running ? "Common.Cancel" : "DNSDiagnostics.Start"), loading: state.running, enabled: canStart, action: {
                if stateBox.with({ $0.running }) { cancel() } else { start() }
            }))
        }
        if !state.running && !state.results.isEmpty {
            let addresses = RegramDNSDiagnostics.orderedAddresses(state.results.flatMap(\.addresses), policy: policy.ipVersion)
            page.section(id: "policyAddresses", header: regramString("DNSDiagnostics.PolicyAddresses")) { rows in
                if addresses.isEmpty {
                    rows.append(page.valueRow(id: "dnsDiagnostics.policyEmpty", title: regramString("DNSDiagnostics.NoPolicyAddresses"), color: "secondary"))
                } else {
                    for (index, address) in addresses.enumerated() {
                        rows.append(page.valueRow(id: "dnsDiagnostics.policy.\(index)", title: address, value: "#\(index + 1)"))
                    }
                }
            }
        }
        for result in state.results {
            let familyTitle = result.family == 4 ? "IPv4 · A" : "IPv6 · AAAA"
            let latency = result.milliseconds.map { String(format: "%.0f ms", $0) } ?? ""
            let header = latency.isEmpty ? familyTitle : "\(familyTitle) · \(latency)"
            page.section(id: "family_\(result.family)", header: header) { rows in
                if result.addresses.isEmpty {
                    rows.append(page.valueRow(id: "dnsDiagnostics.family.\(result.family).failed", title: regramString("DNSDiagnostics.Failed"), color: "red"))
                } else {
                    for (index, address) in result.addresses.enumerated() {
                        rows.append(page.valueRow(id: "dnsDiagnostics.family.\(result.family).\(index)", title: address, value: index == 0 ? latency : ""))
                    }
                }
            }
        }
        return (page, page.buildState(focusItem: focusSetting, inputSync: state.inputSync))
    }
    return host.makeController(
        context: context,
        title: regramString("DNSDiagnostics.Title"),
        identifier: "regram.dnsDiagnostics",
        state: signal,
        onDisappear: cancel,
        onDeinit: {
            generation = UUID()
            request.dispose()
        }
    )
}
