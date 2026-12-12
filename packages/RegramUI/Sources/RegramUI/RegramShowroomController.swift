import AlertsUI
import ChatHistoryModel
import Cocoa
import InputDataUI
import PhoneNumberUtils
import RegramCore
import RegramSignals
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramTheme

private struct RegramShowroomState: Equatable {
    var local: RGLocalGiftsState
    var phoneCode: String
    var phoneNumber: String
    var rating: String
    var stars: String
    var ton: String
    var inputSync: Int = 0
}

public func RegramShowroomController(context: any AccountContextProtocol, focusSetting: String? = nil) -> ViewController {
    let account = regramLocalGiftsAccount(context: context)
    let initial = RGLocalGiftsStore.shared.state(account: account)
    func phoneParts(_ number: String) -> (String, String) {
        let configuration = (AppActions.perform(.phoneNumberCurrentCountriesConfiguration, context) ?? Atomic(value: CountriesConfiguration(countries: []))).with { $0 }
        let code = number.hasPrefix("888") ? "888" : (lookupCountryIdByNumber(number, configuration: configuration)?.1.code ?? "")
        return (code, String(number.dropFirst(code.count)))
    }
    let parts = phoneParts(initial.phoneNumber)
    let initialState = RegramShowroomState(local: initial, phoneCode: parts.0, phoneNumber: parts.1, rating: String(initial.ratingLevel), stars: String(initial.balance), ton: RGLocalGiftCurrency.ton.text(for: initial.tonBalance))
    let stateBox = Atomic(value: initialState)
    let promise = ValuePromise(initialState, ignoreRepeated: true)
    let disposables = DisposableSet()
    func update(_ f: (inout RegramShowroomState) -> Void) {
        promise.set(stateBox.modify { current in var copy = current; f(&copy); return copy })
    }
    func handleResult(_ value: Result<RGLocalGiftsState, RGLocalGiftsError>) {
        if case let .failure(error) = value { alert(for: context.window, info: regramLocalGiftError(error)) }
    }
    func savePhone(_ enabled: Bool) {
        let current = stateBox.with { $0 }
        guard !enabled || RGLocalGiftsStore.normalizedPhone(countryCode: current.phoneCode, number: current.phoneNumber) != nil else {
            alert(for: context.window, info: regramString("LocalPhone.Invalid"))
            return
        }
        let number = enabled ? RGLocalGiftsStore.normalizedPhone(countryCode: current.phoneCode, number: current.phoneNumber)! : RGLocalGiftsStore.shared.state(account: account).phoneNumber
        handleResult(RGLocalGiftsStore.shared.setPhone(account: account, enabled: enabled, number: number))
    }
    func saveRating(_ enabled: Bool) {
        let current = stateBox.with { $0 }
        guard !enabled || Int32(current.rating.trimmingCharacters(in: .whitespacesAndNewlines)).map({ (-RGLocalGiftsStore.maximumRatingLevel...RGLocalGiftsStore.maximumRatingLevel).contains($0) }) == true else {
            alert(for: context.window, info: regramString("LocalRating.Invalid"))
            return
        }
        let level = enabled ? Int32(current.rating.trimmingCharacters(in: .whitespacesAndNewlines))! : RGLocalGiftsStore.shared.state(account: account).ratingLevel
        handleResult(RGLocalGiftsStore.shared.setRating(account: account, enabled: enabled, level: level))
    }
    func saveBalance(_ currency: RGLocalGiftCurrency) {
        let current = stateBox.with { $0 }
        guard let amount = currency.amount(from: currency == .stars ? current.stars : current.ton) else {
            alert(for: context.window, info: regramString("LocalGifts.InvalidAmount"))
            return
        }
        handleResult(RGLocalGiftsStore.shared.setBalance(account: account, balance: amount, currency: currency))
    }
    disposables.add(regramLocalGiftsState(context: context).start(next: { local in
        update { current in
            var changedInputs = false
            if current.local.phoneNumber != local.phoneNumber {
                let parts = phoneParts(local.phoneNumber)
                current.phoneCode = parts.0
                current.phoneNumber = parts.1
                changedInputs = true
            }
            if current.local.ratingLevel != local.ratingLevel {
                current.rating = String(local.ratingLevel)
                changedInputs = true
            }
            if current.local.balance != local.balance {
                current.stars = String(local.balance)
                changedInputs = true
            }
            if current.local.tonBalance != local.tonBalance {
                current.ton = RGLocalGiftCurrency.ton.text(for: local.tonBalance)
                changedInputs = true
            }
            if current.local.enabled != local.enabled {
                changedInputs = true
            }
            if changedInputs { current.inputSync += 1 }
            current.local = local
        }
    }))

    let host = RegramLoomPageControllerHost()
    let signal = combineLatest(promise.get(), regramPreferenceChanges(accountId: context.peerId.toInt64()), appearanceSignal) |> map { state, settings, _ -> (page: RegramLoomDeclarativePage, form: RegramLoomFormState) in
        let page = RegramLoomDeclarativePage()
        page.section(id: "premium", footer: regramString("LocalPremium.Notice") + "\n" + regramString("Showroom.PremiumRefresh")) { rows in
            rows.append(page.toggleRow(id: "localGifts.localPremium", title: regramString("LocalPremium.Title"), on: settings["localPremium"].bool, action: {
                RegramPreferences.shared.update(accountId: context.peerId.toInt64()) { $0["localPremium"] = .bool(!$0["localPremium"].bool) }
            }))
        }
        page.section(id: "phone", header: regramString("LocalPhone.Title"), footer: regramString("LocalPhone.Hint")) { rows in
            rows.append(page.inputRow(id: "localGifts.phone", text: state.phoneCode, label: "+ " + regramString("LocalPhone.CountryCode"), limit: 4, onChange: { value in
                update { $0.phoneCode = value }
            }))
            rows.append(page.inputRow(id: "localGifts.phoneNumber", text: state.phoneNumber, label: regramString("LocalPhone.Number"), limit: 40, onChange: { value in
                update { $0.phoneNumber = value }
            }))
            rows.append(page.toggleRow(id: "localGifts.phoneEnabled", title: regramString("LocalPhone.Enabled"), on: state.local.phoneEnabled, action: {
                savePhone(!RGLocalGiftsStore.shared.state(account: account).phoneEnabled)
            }))
            rows.append(page.actionRow(id: "localGifts.savePhone", title: regramString("LocalPhone.Save"), action: { savePhone(true) }))
        }
        page.section(id: "rating", header: regramString("LocalRating.Title"), footer: regramString("LocalRating.Level") + "\n" + regramString("LocalRating.Hint")) { rows in
            rows.append(page.inputRow(id: "localGifts.rating", text: state.rating, label: regramString("LocalRating.Level"), placeholder: "0", limit: 6, onChange: { value in
                update { $0.rating = value }
            }))
            rows.append(page.toggleRow(id: "localGifts.ratingEnabled", title: regramString("LocalRating.Enabled"), on: state.local.ratingEnabled, action: {
                saveRating(!RGLocalGiftsStore.shared.state(account: account).ratingEnabled)
            }))
            rows.append(page.actionRow(id: "localGifts.saveRating", title: regramString("LocalRating.Save"), action: { saveRating(true) }))
        }
        page.section(id: "giftsToggle", footer: regramString("LocalGifts.Notice")) { rows in
            rows.append(page.toggleRow(id: "localGifts.enabled", title: regramString("LocalGifts.Enabled"), on: state.local.enabled, action: {
                handleResult(RGLocalGiftsStore.shared.setEnabled(account: account, enabled: !RGLocalGiftsStore.shared.state(account: account).enabled))
            }))
        }
        if state.local.enabled {
            page.section(id: "stars", header: regramString("LocalGifts.Balance"), footer: regramString("LocalGifts.BalanceHint") + "\n" + regramString("LocalGifts.NativeHint")) { rows in
                rows.append(page.inputRow(id: "localGifts.balance", text: state.stars, label: regramString("LocalGifts.Balance"), placeholder: "0", limit: 16, onChange: { value in
                    update { $0.stars = value }
                }))
                rows.append(page.actionRow(id: "localGifts.saveBalance", title: regramString("LocalGifts.SaveBalance"), action: { saveBalance(.stars) }))
                rows.append(page.valueRow(id: "localGifts.currentBalance", title: regramString("LocalGifts.CurrentBalance"), value: String(state.local.balance)))
            }
            page.section(id: "ton", header: regramString("LocalGifts.TonBalance"), footer: regramString("LocalGifts.TonHint") + "\n" + regramString("LocalWallet.Hint")) { rows in
                rows.append(page.inputRow(id: "localGifts.tonBalance", text: state.ton, label: regramString("LocalGifts.TonBalance"), placeholder: "0", limit: 26, onChange: { value in
                    update { $0.ton = value }
                }))
                rows.append(page.actionRow(id: "localGifts.saveTonBalance", title: regramString("LocalGifts.SaveTonBalance"), action: { saveBalance(.ton) }))
                rows.append(page.toggleRow(id: "localGifts.walletCard", title: regramString("LocalWallet.Enabled"), on: state.local.walletCardEnabled, action: {
                    handleResult(RGLocalGiftsStore.shared.setWalletCardEnabled(account: account, enabled: !RGLocalGiftsStore.shared.state(account: account).walletCardEnabled))
                }))
            }
        }
        return (page, page.buildState(focusItem: focusSetting, inputSync: state.inputSync))
    }
    return host.makeController(
        context: context,
        title: regramString("Showroom.Title"),
        identifier: "regram.localGifts",
        state: signal,
        onDeinit: { disposables.dispose() }
    )
}

func regramLocalGiftError(_ error: RGLocalGiftsError) -> String {
    let key: String
    switch error {
    case .disabled: key = "LocalGifts.Disabled"
    case .invalidAmount: key = "LocalGifts.InvalidAmount"
    case .insufficientStars: key = "LocalGifts.Insufficient"
    case .insufficientTon: key = "LocalGifts.InsufficientTon"
    case .limitReached: key = "LocalGifts.Limit"
    case .pinnedLimitReached: key = "LocalGifts.PinnedLimit"
    case .storage: key = "LocalGifts.StorageError"
    }
    return regramString(key)
}
