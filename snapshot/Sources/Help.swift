import SwiftUI
extension View {
 func floatingHelp(_ res: LocalizedStringResource) -> some View { help(String(localized:res)) }
 func floatingHelp(verbatim text:String) -> some View { help(text) }
 func floatingHelpDelay(_ delay:Duration) -> some View {self}
}
