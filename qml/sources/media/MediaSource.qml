// SPDX-License-Identifier: GPL-3.0-or-later
//
// The media source (settings sources.media): MediaCore.qml connected to the MPRIS
// players on the session bus, to the optional spectrum analyser and, when the user allows it,
// to the remote cover-art cache. Created by SourceManager while sources.media.enabled is on.
//
// `spectrum` is for the views: {running, levels} — while `running`, the equaliser draws
// `levels` (0..1 per bar) instead of its own animation.

pragma ComponentBehavior: Bound

import QtQuick
import Eyot.Host

MediaCore {
    id: source

    readonly property MprisBus mpris: MprisBus {
        enabled: source.enabled
        onPlayerAppeared: (name, owner) => source.playerAppeared(name, owner)
        onPlayerVanished: name => source.playerVanished(name)
        onRootChanged: (name, changed) => source.rootChanged(name, changed)
        onPlayerChanged: (name, changed, invalidated) => source.playerChanged(name, changed, invalidated)
        onSeeked: (name, positionUs) => source.seeked(name, positionUs)
    }

    readonly property MediaSpectrum spectrum: MediaSpectrum {
        id: analyser
        enabled: source.opts.spectrum
        active: source.spectrumWanted
        bars: source.eqBars
        framerate: source.onBattery ? 10 : 20
        onAvailableChanged: Host.setFeature("spectrum", analyser.available)
        onProblemChanged: if (analyser.problem !== "") Host.report("media", analyser.problem)
    }

    readonly property ArtCache remoteArtCache: ArtCache {
        enabled: source.opts.fetchRemoteArt || source.opts.trustedArtHosts.length > 0
        onReady: (url, path) => source.artReady(url, path)
        onFailed: (url, reason) => source.artFailed(url, reason)
    }

    // Players without a writable Volume: the wheel changes their audio stream's volume, or the
    // default output's (needs PulseAudioQt; without it nothing happens).
    readonly property AudioVolumeWatch audio: AudioVolumeWatch {}
    onVolumeFallback: (playerName, steps) => {
        if (source.audio.available)
            source.audio.adjustApplicationVolume(playerName, steps, source.opts.wheelStep);
    }

    bus: source.mpris
    artCache: source.remoteArtCache
}
