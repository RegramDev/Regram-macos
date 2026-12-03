import Foundation
import WidgetEngineXPC

func installWidgetEngineService() {
    let serviceName = WidgetEngineXPC.embeddedServiceName() ?? "app.regram.macos.WidgetService"
    WidgetEngineXPC.install(serviceName: serviceName)
}
