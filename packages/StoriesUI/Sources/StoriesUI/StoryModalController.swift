import ModalAlerts
import AppAnalytics
import InputDataUI
import Localization
import Postbox
import RegramCore
import TelegramContext
import TelegramCore
import TelegramUtils
import TGUIKit

public enum StoryModalController<Context: AccountContextProtocol> {
    public static func make(context: Context, stories: StoryContentContext, initialId: StoryInitialIndex?, analyticsContext: AnalyticsContext? = nil) -> ModalViewController? {
        guard let environment = InputDataUIHooks.shared.loomEnvironment(darkAppearance) else { return nil }
        let screen = StoryViewerLoomLibrary.make(context: context, stories: stories, initialId: initialId, analyticsContext: analyticsContext)
        return LoomScreens.make(
            .bundled(id: "stories.viewer", bundle: .module),
            environment: environment,
            account: context,
            state: screen.state,
            libraries: screen.libraries,
            media: screen.media,
            layers: screen.layers,
            images: screen.images,
            modal: screen.modal,
            presentation: darkAppearance,
            meta: screen.meta,
            onClose: screen.onClose
        ) as? ModalViewController
    }

    private static func confirmStoryOpening(context: Context, open: @escaping () -> Void) {
        guard RegramPreferences.shared.settings(accountId: context.peerId.toInt64())["warnOnStoriesOpen"].bool else { open(); return }
        let language = appCurrentLanguage.primaryLanguage.languageCode
        verifyAlert_button(for: context.window, information: regramLocalizedString("story.confirmOpen", languageCode: language), successHandler: { _ in open() })
    }

    public static func ShowStories(context: Context, isHidden: Bool, initialId: StoryInitialIndex?, singlePeer: Bool = false, analyticsContext: AnalyticsContext? = nil) {
        confirmStoryOpening(context: context) {
            StoryViewerLoomLibrary.showStories(context: context, isHidden: isHidden, initialId: initialId, singlePeer: singlePeer, analyticsContext: analyticsContext, make: make)
        }
    }

    public static func ShowSingleStory(context: Context, storyId: StoryId, initialId: StoryInitialIndex?, readGlobally: Bool = true, emptyCallback: (() -> Void)? = nil, analyticsContext: AnalyticsContext? = nil) {
        confirmStoryOpening(context: context) {
            StoryViewerLoomLibrary.showSingleStory(context: context, storyId: storyId, initialId: initialId, readGlobally: readGlobally, emptyCallback: emptyCallback, analyticsContext: analyticsContext, make: make)
        }
    }

    public static func ShowListStory(context: Context, listContext: StoryListContext, peerId: PeerId, initialId: StoryInitialIndex?, analyticsContext: AnalyticsContext? = nil) {
        confirmStoryOpening(context: context) {
            StoryViewerLoomLibrary.showListStory(context: context, listContext: listContext, peerId: peerId, initialId: initialId, analyticsContext: analyticsContext, make: make)
        }
    }
}
