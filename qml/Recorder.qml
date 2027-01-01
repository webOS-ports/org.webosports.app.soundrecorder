/*
 * (c) 2026 Herman van Hazendonk <github.com@herrie.org>
 *
 * This program is free software: you can redistribute it and/or modify it
 * under the terms of the GNU General Public License version 3, as published
 * by the Free Software Foundation.
 *
 * This program is distributed in the hope that it will be useful, but
 * WITHOUT ANY WARRANTY; without even the implied warranties of
 * MERCHANTABILITY, SATISFACTORY QUALITY, or FITNESS FOR A PARTICULAR
 * PURPOSE.  See the GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License along
 * with this program.  If not, see <http://www.gnu.org/licenses/>.
 */

import QtQuick
import QtMultimedia

import "js/Recordings.js" as Recordings

/*
 * Records the microphone to a file: Qt Multimedia's CaptureSession with an
 * AudioInput and a MediaRecorder, and nothing else.
 *
 * The session is made from a Component so it can be thrown away and made
 * again: once Qt's GStreamer pipeline has failed (an encoder that will not
 * start), every later recording in the same session fails too.
 *
 * Not in a Loader: a Loader being destroyed asks for its object to be
 * deleted later and then deletes it as its child. Qt Multimedia's session,
 * destroyed while recording, waits for the recording to end in an event loop
 * of its own; when the app is closing that loop runs the deferred delete,
 * the session is destroyed a second time inside its own destructor, and the
 * app crashes.
 */
Item {
    id: engine

    // What the next recording is made with (PreferencesModel).
    property string formatKey: "mp3"
    property int quality: MediaRecorder.NormalQuality
    // 2 for stereo, 1 for mono.
    property int channels: 2
    // QAudioDevice.id as a string, "" for the system's default input.
    property string inputId: ""
    property real inputVolume: 1.0

    // The session in use, made by reset().
    property CaptureSession session: null
    readonly property MediaRecorder mediaRecorder: session ? session.recorder : null
    readonly property bool recording: !!mediaRecorder && mediaRecorder.recorderState === MediaRecorder.RecordingState
    readonly property bool paused: !!mediaRecorder && mediaRecorder.recorderState === MediaRecorder.PausedState
    readonly property bool active: recording || paused
    // Whether the app is using the microphone.
    readonly property bool microphoneOpen: !!session && session.audioInput !== null
    // How long the current recording has run, in ms.
    readonly property real duration: mediaRecorder ? mediaRecorder.duration : 0
    // Recording, and sound is arriving: the recorder's own stream from the
    // microphone is up. The level meter waits for this, see RecordingsPage.
    readonly property bool capturing: recording && duration > 0

    // The app is in front and may use the microphone (main.qml). The
    // microphone is then opened ahead of a recording, for idleCloseDelay:
    // it takes a few tenths of a second to start, which a recording begun
    // with it closed loses from its beginning.
    property bool inFront: false
    // How long the microphone stays open with nothing recording, in ms.
    property int idleCloseDelay: 10000

    onInFrontChanged: {
        if (inFront)
            openMicrophone();
        else
            closeMicrophone();
    }

    // The file being written, and the last error in words ("" for none).
    property string currentPath: ""
    property string error: ""

    // A recording is finished and on disk.
    signal saved(string path, real durationMs)
    // A recording failed; what was written of it is at path (may be empty).
    signal failed(string path, string reason)

    readonly property var inputs: mediaDevices.audioInputs

    // The formats Qt Multimedia can write here (Recordings.offered()), MP3
    // until worked out at start. Not a binding: setting the probe's format
    // writes back into it, which a binding reading it would see as a loop.
    property var formats: [Recordings.formats[0]]

    Component.onCompleted: {
        reset();
        formats = Recordings.offered(function(container, codec) {
            var f = probeRecorder.mediaFormat;
            f.fileFormat = MediaFormat.FileFormat[container];
            return f.supportedAudioCodecs(MediaFormat.Encode).indexOf(MediaFormat.AudioCodec[codec]) >= 0;
        });
    }

    // The format a recording made now would have: the preference's, or MP3
    // when that one cannot be written here.
    function formatFor(key) {
        return Recordings.chosen(key, formats);
    }

    // QAudioDevice.id is a QByteArray, an ArrayBuffer in QML.
    function deviceIdString(device) {
        if (!device || !device.id)
            return "";
        var bytes = new Uint8Array(device.id);
        var s = "";
        for (var i = 0; i < bytes.length; i++)
            s += String.fromCharCode(bytes[i]);
        return s;
    }

    function inputDevice() {
        if (inputId !== "") {
            for (var i = 0; i < inputs.length; i++) {
                if (deviceIdString(inputs[i]) === inputId)
                    return inputs[i];
            }
        }
        return mediaDevices.defaultAudioInput;
    }

    /*
     * Starts recording to path (with its extension). Returns false when
     * the recorder is not ready; error says why.
     */
    function start(path) {
        if (active || !mediaRecorder)
            return false;
        error = "";
        lastDuration = 0;
        stopping = false;

        // The scoped names: MediaFormat.FLAC alone is the file format's
        // value, which as a codec means something else.
        var f = formatFor(formatKey);
        var mf = mediaRecorder.mediaFormat;
        mf.fileFormat = MediaFormat.FileFormat[f.container];
        mf.audioCodec = MediaFormat.AudioCodec[f.codec];
        mf.videoCodec = MediaFormat.VideoCodec.Unspecified;
        mediaRecorder.mediaFormat = mf;
        mediaRecorder.quality = quality;
        mediaRecorder.audioChannelCount = channels;
        attachMicrophone();

        currentPath = path;
        mediaRecorder.outputLocation = "file://" + path;
        mediaRecorder.record();
        return true;
    }

    function pause() {
        if (recording)
            mediaRecorder.pause();
    }

    function resume() {
        if (paused)
            mediaRecorder.record();
    }

    function stop() {
        if (!active)
            return;
        stopping = true;
        mediaRecorder.stop();
    }

    // Followed while recording: the recorder's duration is 0 again once it
    // has stopped, and saved() should say how long the recording was.
    property real lastDuration: 0
    property bool stopping: false

    function attachMicrophone() {
        session.microphone.device = inputDevice();
        session.microphone.volume = inputVolume;
        session.audioInput = session.microphone;
    }

    // Opens the microphone ahead of a recording; it is closed again after
    // idleCloseDelay unless one has started.
    function openMicrophone() {
        if (!session)
            return;
        if (!active)
            attachMicrophone();
        idleTimer.restart();
    }

    // A session with an audio input listens to it, recording or not: the
    // microphone would be in use for as long as the app is open.
    function closeMicrophone() {
        idleTimer.stop();
        if (!active && session)
            session.audioInput = null;
    }

    // A recording has ended: another may follow while the app is in front.
    function recordingEnded() {
        if (active)
            return;
        if (inFront)
            idleTimer.restart();
        else
            closeMicrophone();
    }

    Timer {
        id: idleTimer
        interval: engine.idleCloseDelay
        onTriggered: engine.closeMicrophone()
    }

    // A new session in place of the one in use, if any; it has no input
    // yet.
    function reset() {
        var old = session;
        session = sessionComponent.createObject(engine);
        if (old)
            old.destroy();
        if (inFront)
            openMicrophone();
    }

    MediaDevices {
        id: mediaDevices
    }

    // Only asked what it can write; never records.
    MediaRecorder {
        id: probeRecorder
    }

    Component {
        id: sessionComponent

        CaptureSession {
            // The session's audioInput only while recording and shortly
            // before and after, see openMicrophone() and closeMicrophone().
            readonly property AudioInput microphone: AudioInput {}

            recorder: MediaRecorder {
                onDurationChanged: function(ms) { if (ms > 0) engine.lastDuration = ms; }

                onRecorderStateChanged: {
                    if (recorderState !== MediaRecorder.StoppedState)
                        return;
                    Qt.callLater(engine.recordingEnded);
                    if (engine.currentPath === "")
                        return;
                    var path = engine.currentPath;
                    engine.currentPath = "";
                    if (engine.error === "")
                        engine.saved(path, engine.lastDuration);
                }

                onErrorOccurred: function(code, message) {
                    console.warn("Recorder: " + message);
                    engine.error = message || "Recording failed";
                    var path = engine.currentPath;
                    engine.currentPath = "";
                    engine.failed(path, engine.error);
                    // A failed pipeline stays failed: start again from scratch.
                    Qt.callLater(engine.reset);
                }
            }
        }
    }
}
