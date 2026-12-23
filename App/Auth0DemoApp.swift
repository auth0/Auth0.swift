import SwiftUI
import Auth0

@main
struct Auth0DemoApp: App {
    var body: some Scene {
        WindowGroup {
            rootView
                #if WEB_AUTH_PLATFORM
                // An SFSafariViewController can't capture the redirect to the callback URL: the system opens the app with
                // it, and the SDK has to be handed that URL. An ASWebAuthenticationSession needs none of this.
                .onOpenURL { url in WebAuthentication.resume(with: url) }
                #endif
        }
    }

    @ViewBuilder
    private var rootView: some View {
        #if os(macOS)
        ContentView()
        #else
        ContentView()
            .withWindowReader()
        #endif
    }
}
