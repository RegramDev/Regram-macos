import ChatHistoryModel
import Foundation
import TGUIKit
import TelegramCore
import Postbox
import RegramCore
import SwiftSignalKit
import TelegramContext
import InputDataUI

public func Star_TransactionScreen(
    context: (any AccountContextProtocol),
    fromPeerId: PeerId,
    peer: EnginePeer?,
    transaction: StarsContext.State.Transaction,
    purpose: Star_TransactionPurpose = .payment,
    reference: StarGiftReference? = nil,
    profileContext: ProfileGiftsContext? = nil,
    currency: CurrencyAmount.Currency = .stars,
    transactionUpdates: Signal<StarsContext.State.Transaction, NoError>? = nil,
    localPurchaseId: UUID? = nil
) -> ModalViewController? {
    let localMarker = localPurchaseId != nil || transaction.starGift.map(regramIsLocalGift) == true
    let localDetails = localMarker ? RegramLocalGiftDetails(context: context, purchaseId: localPurchaseId ?? transaction.starGift.flatMap { regramLocalGiftPurchaseId(context: context, gift: $0) }) : nil
    if localMarker && localDetails == nil {
        regramUnavailableLocalGift(context: context)
        return nil
    }
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let config = StarTransactionLoomLibrary.make(
        context: context,
        fromPeerId: fromPeerId,
        peer: peer,
        transaction: transaction,
        purpose: purpose,
        reference: reference,
        profileContext: profileContext,
        currency: currency,
        transactionUpdates: transactionUpdates,
        localDetails: localDetails
    )
    let controller = LoomScreens.make(
        .bundled(id: "stars.transaction", bundle: .module),
        environment: environment,
        account: context,
        libraries: config.libraries,
        media: config.media,
        layers: config.layers,
        images: config.images,
        hostTextRegistry: config.hostTextRegistry,
        aboveNativesInScrolls: true,
        meta: config.meta,
        onClose: config.onClose
    ) as? LoomModalController
    config.bindClose { [weak controller] in
        controller?.modal?.close()
    }
    controller?.onAppear = { [localDetails] _ in
        localDetails?.setActive(true)
    }
    return controller
}
