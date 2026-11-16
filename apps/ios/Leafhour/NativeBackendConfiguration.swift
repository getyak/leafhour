import Foundation

/// The isolated migration backend is available only to a reviewed Debug launch.
/// Its credentials and pending local work never share the production namespace.
enum NativeBackendConfiguration {
    static var isAuthAcceptance: Bool {
        #if DEBUG
        ProcessInfo.processInfo.environment["LEAFHOUR_AUTH_ACCEPTANCE_ORIGIN"] == "https://acceptance.leafhour.com"
        #else
        false
        #endif
    }
    static var origin: URL { URL(string: isAuthAcceptance ? "https://acceptance.leafhour.com" : "https://leafhour.com")! }
    static var keychainAccount: String { isAuthAcceptance ? "acceptance.leafhour.com" : "leafhour.com" }
    static var supportDirectoryName: String { isAuthAcceptance ? "LeafhourAuthAcceptance" : "Leafhour" }
}
