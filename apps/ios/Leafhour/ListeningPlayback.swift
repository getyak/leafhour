import SwiftUI
import LeafhourCore

/// The app owns audio; presenting or dismissing a reader only changes its surface.
@MainActor @Observable final class ListeningPlayback {
    private(set) var session: ReaderSession?
    private(set) var speech: ReaderSpeech?
    private(set) var opensInReader = false
    var collapsed = false
    private(set) var notice: String?
    @ObservationIgnored var onSessionChanged: (() -> Void)?
    @ObservationIgnored private var library: OfflineLibrary?
    @ObservationIgnored private var scope = UUID()
    @ObservationIgnored private var writes: Task<Void, Never>?
    private(set) var intentRevision: UInt = 0

    func speech(for session: ReaderSession) -> ReaderSpeech? { self.session === session ? speech : nil }
    func owns(_ speech: ReaderSpeech) -> Bool { self.speech === speech }
    func retains(_ session: ReaderSession) -> Bool { self.session === session }
    func preferReader(_ preferred: Bool, for speech: ReaderSpeech) {
        if owns(speech) { opensInReader = preferred }
    }

    func connect(_ session: ReaderSession, speech: ReaderSpeech, library: OfflineLibrary?) {
        let marker = scope
        speech.onPlaybackStarted = { [weak self, weak session, weak speech] in
            guard let self, let session, let speech else { return }
            guard self.scope == marker else { speech.stop(); return }
            self.adopt(session, speech: speech, library: library)
        }
        speech.onListeningEnded = { [weak self, weak speech] in
            guard let self, let speech, self.scope == marker, self.owns(speech) else { return false }
            self.stop()
            return true
        }
        speech.flushListeningEnd = { [weak self, weak session] in
            if let session { await session.flush() }
            await self?.flush()
        }
    }

    private func adopt(_ session: ReaderSession, speech: ReaderSpeech, library: OfflineLibrary?) {
        guard self.session !== session || self.speech !== speech else { return }
        if let old = self.speech, old !== speech {
            old.onPlaybackStarted = nil
            old.releasePresentation()
        }
        intentRevision &+= 1
        speech.prefersIndependentListeningResume = true
        self.session = session; self.speech = speech; self.library = library; notice = nil; opensInReader = false
        observeVerification(session)
        persist(); onSessionChanged?()
    }

    func restore(_ session: ReaderSession, speech: ReaderSpeech, resume: ListeningResume, library: OfflineLibrary) {
        guard self.session == nil else { return }
        speech.prefersIndependentListeningResume = true
        speech.chooseVoice(resume.voiceID); speech.speed = resume.speed
        connect(session, speech: speech, library: library)
        self.session = session; self.speech = speech; self.library = library
        session.setReadingVisible(false)
        observeVerification(session)
        onSessionChanged?()
    }

    private func observeVerification(_ session: ReaderSession) {
        withObservationTracking { _ = session.packageVerificationError } onChange: { [weak self, weak session] in
            Task { @MainActor in
                guard let self, let session, self.retains(session) else { return }
                if session.packageVerificationError != nil { self.stop() }
                else { self.observeVerification(session) }
            }
        }
    }

    func persist() {
        guard let session, let speech, let library else { return }
        let value = ListeningResume(bookID: session.book.id, sourceVersion: session.book.sourceVersion,
            voiceID: speech.voiceID, speed: speech.savedSpeed)
        enqueue(value, library: library)
    }

    private func enqueue(_ value: ListeningResume?, library: OfflineLibrary) {
        let previous = writes, marker = scope
        writes = Task { [weak self] in
            await previous?.value
            do { try await library.saveListeningResume(value) }
            catch {
                guard let self, self.scope == marker else { return }
                self.notice = L("听书入口暂未保存，当前位置仍保留在此书中。")
            }
        }
    }

    func flush() async { await writes?.value }

    /// Explicit ending suppresses relaunch restoration; position remains in ReaderState.
    func stop() {
        intentRevision &+= 1
        if let library { enqueue(nil, library: library) }
        speech?.releasePresentation()
        session = nil; speech = nil; library = nil; collapsed = false; opensInReader = false
        onSessionChanged?()
    }

    /// Account transitions invalidate even callbacks held by an old reader.
    func reset() {
        scope = UUID(); intentRevision &+= 1
        speech?.onPlaybackStarted = nil; speech?.releasePresentation()
        session = nil; speech = nil; library = nil; collapsed = false; notice = nil; opensInReader = false
        onSessionChanged?()
    }
}
