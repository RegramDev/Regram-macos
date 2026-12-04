import Foundation
import TelegramCore

func chatListFolderSelectionIsLocked(_ data: FilterData, selectsAnotherFolder: Bool, isPremium: Bool, freeLimit: Int) -> Bool {
    guard selectsAnotherFolder, !isPremium, data.filter != .allChats, let index = data.tabs.firstIndex(of: data.filter) else {
        return false
    }
    let customIndex = data.tabs.prefix(index).filter { $0 != .allChats }.count
    return customIndex >= freeLimit
}
