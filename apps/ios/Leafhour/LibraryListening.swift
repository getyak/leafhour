import SwiftUI
import LeafhourCore

extension LibraryModel {
    func showListening(contents: Bool = false, preferListening: Bool = false) {
        guard let session = listening.session else { return }
        readerSurfaceMode = !contents && !preferListening && listening.opensInReader ? .reading : .listening
        listeningOpensContents = contents
        if readerSurfaceMode == .reading { listening.speech?.following = true }
        reader = session
    }

    func toggleListening() async {
        guard let session = listening.session, let speech = listening.speech,
              session.packageVerificationError == nil else { return }
        if speech.playing || speech.paused { speech.toggle(session); return }
        let intent = listening.intentRevision, owner = importAccountContext, command = speech.playbackCommandRevision
        await speech.prepareNaturalVoices(session, cloud: account == nil ? nil : cloud)
        guard owner == importAccountContext, intent == listening.intentRevision, listening.retains(session),
              session.packageVerificationError == nil else { return }
        await speech.prepareArtwork(session, cloud: account == nil ? nil : cloud, library: library,
            traits: UITraitCollection(userInterfaceStyle: .unspecified))
        guard owner == importAccountContext, intent == listening.intentRevision, listening.retains(session),
              command == speech.playbackCommandRevision, !speech.playing, !speech.paused else { return }
        speech.resumeListening(session)
    }
}
