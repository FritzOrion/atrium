/// What a page asked to capture.
public enum MediaRequest: Hashable, Sendable {
    case microphone
    case camera
    case cameraAndMicrophone
}

extension EmbeddedSite {
    /// Whether a page may capture what it asked for.
    ///
    /// The site's own secure pages may use the microphone, for their voice features. Nothing may use the
    /// camera, which the tabs don't need. Other websites, and pages that aren't secure, get neither.
    ///
    /// The system still asks the owner the first time Atrium uses the microphone. Taking a photo to attach on
    /// iPhone and iPad goes through the system's own picker, not this.
    public func allowsCapture(_ request: MediaRequest, scheme: String, host: String) -> Bool {
        request == .microphone && scheme.lowercased() == "https" && owns(host: host)
    }
}
