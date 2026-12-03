import AppAnalytics
import InputDataUI
import LoomCore
import Postbox
import TelegramCore

public enum ChannelAdminLoomScreens {
    private static func peerId(_ key: String, from arguments: LoomScreenArguments) -> PeerId? {
        if let peerId = arguments.native(key, as: PeerId.self) {
            return peerId
        }
        if let raw = arguments.state[key]?.asInt {
            return PeerId(Int64(raw))
        }
        if let text = arguments.state[key]?.asString, let raw = Int64(text) {
            return PeerId(raw)
        }
        return nil
    }

    public static func register() {
        LoomScreenRegistry.register("channel.admins", bundle: .module, makeLibraries: { context, arguments in
            guard let peerId = Self.peerId("peerId", from: arguments) else {
                return nil
            }
            var readOnly = arguments.native("readOnly", as: Bool.self) ?? false
            if !readOnly, case let .bool(flag) = arguments.state["readOnly"] {
                readOnly = flag
            }
            return ChannelAdminsLoomLibrary.make(context: context, peerId: peerId, readOnly: readOnly)
        })
        LoomScreenRegistry.register("channel.admin", bundle: .module, makeLibraries: { context, arguments in
            guard let peerId = Self.peerId("peerId", from: arguments),
                  let adminId = Self.peerId("adminId", from: arguments) else {
                return nil
            }
            let initialParticipant = arguments.native("initialParticipant", as: ChannelParticipant.self)
            let analyticsContext = arguments.native("analyticsContext", as: AnalyticsContext.self)
            let origin = ChannelAdminLoomLibrary.analytics(context: context, peerId: peerId, adminId: adminId, initialParticipant: initialParticipant, inherited: analyticsContext)
            let presentation = origin.beginPresentation()
            defer { presentation.end() }
            let updated = arguments.native("updated", as: ((TelegramChatAdminRights?) -> Void).self) ?? { _ in }
            let upgradedToSupergroup = arguments.native("upgradedToSupergroup", as: ((PeerId, @escaping () -> Void) -> Void).self) ?? { _, _ in }
            return ChannelAdminLoomLibrary.make(
                context: context,
                peerId: peerId,
                adminId: adminId,
                initialParticipant: initialParticipant,
                origin: origin,
                updated: updated,
                upgradedToSupergroup: upgradedToSupergroup
            )
        })
    }
}
