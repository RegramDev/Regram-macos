import Cocoa
import Localization

class MMMenuItem: NSMenuItem {
    override var title: String {
        get {
            if let identifier = identifier?.rawValue {
                let appName = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Reza"
                return _NSLocalizedString("\(identifier).title").replacingOccurrences(of: "Telegram", with: appName)
            }
            return super.title
        }
        set {
            super.title = newValue
        }
    }
}


class MMMenu : NSMenu {
    override var title: String {
       
        get {
            if let identifier = identifier?.rawValue {
                let appName = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Reza"
                return _NSLocalizedString("\(identifier).title").replacingOccurrences(of: "Telegram", with: appName)
            }
            return super.title
        }
        set {
            super.title = newValue
        }
        
    }
}
