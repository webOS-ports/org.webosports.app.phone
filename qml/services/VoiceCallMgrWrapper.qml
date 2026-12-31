/*
 * Copyright (C) 2015 Simon Busch <morphis@gravedo.de>
 * Copyright (C) 2016 Christophe Chapuis <chris.chapuis@gmail.com>
 * Copyright (C) 2026 WebOS Ports
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program.  If not, see <http://www.gnu.org/licenses/>
 */

import QtQuick 2.0
import QtQml 2.2

import LuneOS.Service 1.0
import LuneOS.System 1.0
import org.nemomobile.voicecall 1.0

import "../model"
import "CallMessages.js" as CallMessages
import "DialStringParser.js" as DialStringParser
import "IncomingCallsService.js" as IncomingCallsService

/**
 * Owns every call in progress and the call-control operations that act on more
 * than one of them at a time.
 *
 * The legacy Enyo app called this the CallSynergizer: it kept a list of "lines",
 * each of which could hold a single call or a conference, and knew which
 * operations were legal for a given combination. That model is reproduced here
 * over the nemo voicecall manager.
 */
Item {
    id: root

    LunaService {
        id: __lunaNextLS2Service
        name: "org.webosports.app.phone"
    }

    /// The nemo call manager. A var rather than a VoiceCallManager so the
    /// tests can put a stand-in in its place that behaves like the real
    /// daemon, which the mock in luneos-components does not (see
    /// activeVoiceCall below).
    property var manager: voiceCallManagerId

    /// The oFono modem calls are dialled on (TelephonyManager.voiceModemPath).
    /// Empty leaves it to the nemo manager, which takes its first provider.
    property string modemPath: ""

    VoiceCallManager {
        id: voiceCallManagerId
    }

    readonly property var calls: manager ? manager.voiceCalls : null

    /**
     * What the nemo manager calls its active call. Not the call in the
     * active state: voicecall-manager makes the first call it is told about
     * its activeVoiceCall and keeps it until that call is removed
     * (src/voicecallmanager.cpp, onVoiceCallAdded / onVoiceCallRemoved),
     * whatever the call does meanwhile. With a call waiting taken by hold
     * and answer it is the call on hold. Ask currentCall() for the call
     * the user is talking on.
     */
    readonly property var activeVoiceCall: manager ? manager.activeVoiceCall : null

    property string countryCode: 'US'

    /// The Synergy transport registry. Calls placed over a messaging connector
    /// go through the matching SynergyTransport instead of the modem.
    property CallTransports callTransports

    /// One driver per non-cellular transport, keyed by templateId.
    property var synergyTransports: ({})

    property var heldCall: null
    property string _dialNumberAfterHold: ""

    // Post-dial string ("555,,1234") waiting for its call to connect, keyed by
    // the handlerId of the call it belongs to.
    property var _postDialStrings: ({})

    signal activeCall(var voiceCall);
    signal outgoingCall(var voiceCall);
    signal incomingCall(var voiceCall);
    signal endingCall(var voiceCall);
    signal resetCall(var voiceCall);

    /// A call could not be placed. `reason` keys into CallMessages.dialFailure.
    signal dialFailed(string number, string reason);
    /// A call we placed was declined, met a busy line or was not answered.
    /// `reason` keys into CallMessages.callNotTaken.
    signal callNotTaken(string number, string reason);
    /// A merge or split was refused. Nothing changed: the calls stay as they
    /// were. `message` is for the user.
    signal callControlFailed(string message);
    /// A connected call went away without either side hanging up. `reason`
    /// keys into CallMessages.droppedCall.
    signal callDropped(var voiceCall, string reason);
    /// A call ended the ordinary way (CallEndClassifier.ended): neither
    /// dropped nor failed nor declined, busy or unanswered.
    signal callEnded(var voiceCall);
    /// The far side of a messaging call started video: ask the user (legacy
    /// "Switch to video?").
    signal videoRequested(var voiceCall);
    /// A call started or stopped showing the far side's picture.
    signal callVideoChanged(var voiceCall);

    /// The device can send video (luneos-rtc-engine's capabilities, which
    /// honour the device's own video-call setting). Asked the first time a
    /// call offers video; false until then.
    property bool videoSendCapable: false

    /**
     * Call inventory
     **/

    readonly property int callCount: {
        callsRevision;
        return allCallsList.length;
    }
    readonly property bool hasCall: callCount > 0

    // Bumped whenever a call is added, removed or changes state. Bindings that
    // have to be recomputed by walking the call list depend on this, since the
    // list itself is a C++ model whose contents are not individually bindable.
    property int callsRevision: 0

    function callAt(index) {
        return allCallsList[index] || null;
    }

    /**
     * Every call in progress, whichever transport it is on, as a plain array so
     * views can use it as a model.
     *
     * Cellular calls come from the nemo manager and Synergy calls from the
     * connectors, but both are voice call handlers by the time they get here,
     * so nothing downstream has to tell them apart.
     */
    property var allCallsList: {
        callsRevision; // establish the dependency
        var result = [];
        for (var i = 0; i < (calls ? calls.count : 0); ++i) {
            var call = calls.instance(i);
            if (call) result.push(call);
        }

        for (var transportId in synergyTransports)
            result = result.concat(synergyTransports[transportId].calls);

        return result;
    }

    function allCalls() {
        return allCallsList;
    }

    function callsWithStatus(status) {
        return allCalls().filter(function(call) { return call.status === status; });
    }

    function incomingVoiceCall() {
        var incoming = callsWithStatus(VoiceCall.STATUS_INCOMING);
        if (incoming.length > 0) return incoming[0];

        var waiting = callsWithStatus(VoiceCall.STATUS_WAITING);
        return waiting.length > 0 ? waiting[0] : null;
    }

    function heldVoiceCall() {
        var held = callsWithStatus(VoiceCall.STATUS_HELD);
        return held.length > 0 ? held[0] : null;
    }

    /**
     * The call the user is talking on: a call in the active state, or failing
     * that one being dialled. Never a call on hold or one still ringing.
     *
     * Not activeVoiceCall on its own say-so. That is the first call of the
     * lot, held or not (see above), and taking it for the active one sent
     * every Swap to the held call - whose hold(true) does nothing, since it
     * is already held - so swapping did nothing at all, and the headset
     * button hung up the held call instead of the one being talked on. It is
     * still preferred when it really is active, so a single call and a
     * conference come out as before.
     */
    function currentCall() {
        if (activeVoiceCall && activeVoiceCall.status === VoiceCall.STATUS_ACTIVE)
            return activeVoiceCall;

        var active = callsWithStatus(VoiceCall.STATUS_ACTIVE);
        if (active.length > 0)
            return active[0];

        var outgoing = callsWithStatus(VoiceCall.STATUS_DIALING)
                           .concat(callsWithStatus(VoiceCall.STATUS_ALERTING));
        return outgoing.length > 0 ? outgoing[0] : null;
    }

    /**
     * The call the call screen should show once `endedHandlerId` has gone,
     * or null if it was the last. The one being talked on, else the one on
     * hold, else whatever else is left (one being dialled or ringing).
     *
     * The ended call can still be in the list - its disconnected state
     * comes before its row goes - or already out of it, when it went
     * without reporting one; neither counts.
     */
    function callAfterEnding(endedHandlerId) {
        var remaining = allCalls().filter(function(call) {
            return call.handlerId !== endedHandlerId &&
                   call.status !== VoiceCall.STATUS_DISCONNECTED &&
                   call.status !== VoiceCall.STATUS_NULL;
        });
        if (remaining.length === 0)
            return null;

        function first(status) {
            for (var i = 0; i < remaining.length; ++i) {
                if (remaining[i].status === status)
                    return remaining[i];
            }
            return null;
        }
        return first(VoiceCall.STATUS_ACTIVE) || first(VoiceCall.STATUS_HELD)
            || first(VoiceCall.STATUS_DIALING) || first(VoiceCall.STATUS_ALERTING)
            || remaining[0];
    }

    /**
     * A ringing call that comes in on top of another one: a call waiting.
     * Legacy put that up in its popup strip over the call card, never as a
     * page in place of it (see PhoneWindow.onIncomingCall).
     */
    function isCallWaiting(voiceCall) {
        if (!voiceCall)
            return false;
        if (voiceCall.status === VoiceCall.STATUS_WAITING)
            return true;
        return allCalls().some(function(call) {
            return call !== voiceCall &&
                   (call.status === VoiceCall.STATUS_ACTIVE ||
                    call.status === VoiceCall.STATUS_HELD ||
                    call.status === VoiceCall.STATUS_DIALING ||
                    call.status === VoiceCall.STATUS_ALERTING);
        });
    }

    function conferenceCall() {
        var conference = allCalls().filter(function(call) { return call.isMultiparty; });
        return conference.length > 0 ? conference[0] : null;
    }

    /**
     * Which controls the active call UI should offer. Mirrors the legacy
     * AbstractCallButtons rules: with one call you can only hang up, with two
     * you can swap and merge, and once merged you can split again.
     */
    readonly property bool hasConference: {
        callsRevision;
        return allCallsList.some(function(call) { return call.isMultiparty; });
    }
    readonly property bool hasHeldCall: {
        callsRevision;
        return allCallsList.some(function(call) { return call.status === VoiceCall.STATUS_HELD; });
    }

    /// A call in the active state. Not just activeVoiceCall being set: that
    /// is the held call once the other has gone, and counting it here offered
    /// Swap - to nothing - instead of Resume.
    readonly property bool hasActiveCall: {
        callsRevision;
        return allCallsList.some(function(call) { return call.status === VoiceCall.STATUS_ACTIVE; });
    }

    readonly property bool hasRingingCall: {
        callsRevision;
        return allCallsList.some(function(call) {
            return call.status === VoiceCall.STATUS_INCOMING || call.status === VoiceCall.STATUS_WAITING;
        });
    }

    readonly property bool hasOutgoingCall: {
        callsRevision;
        return allCallsList.some(function(call) {
            return call.status === VoiceCall.STATUS_DIALING || call.status === VoiceCall.STATUS_ALERTING;
        });
    }

    /**
     * A call that needs the modem's voice path: talking, on hold, or dialling
     * out (ringback and early media come through the voice path too). Not an
     * incoming call that is only ringing - the ringtone plays on the normal
     * output, and the voicecall profile would take it away from the speaker.
     *
     * Cellular calls only. A Synergy call goes over the normal audio path,
     * and its connector reports it to audiod itself (phone/CallStatusUpdate,
     * with its own transport); counting it here told audiod it was a modem
     * call, which moved its audio onto the voicecall profile.
     *
     * Not hasActiveCall either: the manager makes a ringing call its
     * activeVoiceCall, so that flag is already true while the phone rings,
     * which put audiod into the call (and paused the music) before anyone
     * had answered. Every call has to be positively in one of the states
     * below - a freshly reported call starts out with no status at all, and
     * "not ringing" let that through for a moment too.
     */
    readonly property bool hasCellularCallInProgress: {
        callsRevision;
        function inProgress(call) {
            return !!call &&
                   (call.status === VoiceCall.STATUS_ACTIVE ||
                    call.status === VoiceCall.STATUS_HELD ||
                    call.status === VoiceCall.STATUS_DIALING ||
                    call.status === VoiceCall.STATUS_ALERTING);
        }
        if (inProgress(activeVoiceCall))
            return true;
        for (var i = 0; i < (calls ? calls.count : 0); ++i) {
            if (inProgress(calls.instance(i)))
                return true;
        }
        return false;
    }

    /**
     * A call in progress on any transport, cellular or Synergy, in the same
     * states as above: what the call screens follow. audiod hears about the
     * cellular ones only (hasCellularCallInProgress).
     */
    readonly property bool hasCallInProgress: {
        callsRevision;
        return allCallsList.some(function(call) {
            return call.status === VoiceCall.STATUS_ACTIVE ||
                   call.status === VoiceCall.STATUS_HELD ||
                   call.status === VoiceCall.STATUS_DIALING ||
                   call.status === VoiceCall.STATUS_ALERTING;
        });
    }

    readonly property bool canSwap: hasActiveCall && hasHeldCall
    /**
     * Calls on hold and none to talk on: the active one ended - here or at
     * the other end - and left the held one behind. Legacy's single held
     * line showed Disconnect and Resume (AbstractCallButtons.singleFullResume)
     * and left the call on hold until Resume was tapped; so does this. Not
     * while a call rings or is dialled: oFono's SwapCalls would take a
     * waiting call instead, and an outgoing one is the call being made.
     */
    readonly property bool canResume: hasHeldCall && !hasActiveCall && !hasRingingCall && !hasOutgoingCall
    /**
     * The biggest conference there can be (3GPP 22.084: five others), as
     * legacy, which took the merge button away at that size. A call on hold
     * or in the conference can join the other, as on legacy: oFono's
     * CreateMultiparty joins whatever is active with whatever is held.
     */
    readonly property int maxConferenceSize: 5
    readonly property int conferenceSize: {
        callsRevision;
        return allCallsList.filter(function(call) { return call.isMultiparty; }).length;
    }
    readonly property bool canMerge: canSwap && conferenceSize < maxConferenceSize
    /// oFono's PrivateChat refuses with any call on hold, and legacy's extract
    /// was off unless the conference was the active line.
    readonly property bool canSplit: hasConference && !hasHeldCall
    readonly property bool canAddCall: callCount > 0 && callCount < 2 && hasActiveCall
    readonly property bool canHangupAll: callCount > 1

    /**
     * Dialling
     **/

    function dial(number) {
        _dialWithPostDial(number, "", undefined, "");
    }

    /**
     * Places a call over a specific Synergy transport. `transport` is an
     * account templateId; an empty one means the modem.
     */
    function dialOver(number, transport, video) {
        _pendingTransport = transport || "";
        _pendingVideo = video === true;
        _dialWithPostDial(number, "", undefined, _pendingTransport);
    }

    /**
     * Dials `number`, then sends `postDial` as DTMF once the call connects.
     * `hideCallerId` maps onto the CLIR prefixes the modem understands.
     */
    function dialFull(number, postDial, hideCallerId, transport, video) {
        var target = number;
        // CLIR prefixes only mean anything to the modem.
        if (!transport || transport === _cellularTransport()) {
            if (hideCallerId === true)
                target = "#31#" + number;
            else if (hideCallerId === false)
                target = "*31#" + number;
        }

        _pendingTransport = transport || "";
        _pendingVideo = video === true;
        _dialWithPostDial(target, postDial, number, _pendingTransport);
    }

    function _dialWithPostDial(number, postDial, displayNumber, transport) {
        // With a call already up, hold it first and dial once it is on hold.
        var ongoing = currentCall();
        if (ongoing && ongoing.status === VoiceCall.STATUS_ACTIVE && !heldCall) {
            _dialNumberAfterHold = number;
            _dialTransportAfterHold = transport || "";
            _pendingPostDial = postDial || "";
            ongoing.hold(true);
            return;
        }

        _pendingPostDial = postDial || "";
        _pendingDialNumber = displayNumber || number;
        _dialAttemptedAt = Date.now();
        _dial(number, transport);
    }

    property string _pendingPostDial: ""
    property string _pendingDialNumber: ""

    /*
     * When that dial was asked for. A dial is only in flight for a moment --
     * either a call appears or the attempt has failed -- and after that the
     * errors the call manager reports are nothing to do with it. Without this
     * a dial that never became a call leaves the next unrelated error, and on
     * a phone whose radio keeps changing technology there are plenty, showing
     * "No service" to someone who is not dialling.
     */
    property double _dialAttemptedAt: 0
    readonly property int _dialInFlightMs: 15000

    property string _pendingTransport: ""
    property bool _pendingVideo: false
    property string _dialTransportAfterHold: ""

    function hangupAll() {
        hangupCalls(allCallsList);
    }

    /**
     * Ends every call in progress - talking, held, being dialled - and lets
     * a ringing one be: what the call card's own hangup does. A call waiting
     * rings in the strip over the card, and is answered or ignored there;
     * ending the calls on the card used to reject it as well.
     */
    function hangupInProgress() {
        hangupCalls(allCallsList.filter(function(call) {
            return call.status !== VoiceCall.STATUS_INCOMING && call.status !== VoiceCall.STATUS_WAITING;
        }));
    }

    /*
     * Ends `calls` one at a time, each once the one before has gone. oFono
     * takes one call control request at a time and refuses the next with
     * InProgress until the last is done, so hanging up on two calls in one
     * go ended the first and left the second up: a conference tapped off
     * was still there with one person in it.
     */
    property var _hangupQueue: []
    property string _hangupWaitingFor: ""
    property int _hangupTurnMs: 5000

    function hangupCalls(calls) {
        _hangupQueue = calls.map(function(call) { return call.handlerId; });
        _hangupWaitingFor = "";
        _hangupNext();
    }

    function _callInProgress(handlerId) {
        var found = allCallsList.filter(function(call) {
            return call.handlerId === handlerId && call.status !== VoiceCall.STATUS_DISCONNECTED;
        });
        return found.length > 0 ? found[0] : null;
    }

    function _hangupNext() {
        if (_hangupWaitingFor.length > 0 && _callInProgress(_hangupWaitingFor))
            return;

        _hangupWaitingFor = "";
        while (_hangupQueue.length > 0) {
            var handlerId = _hangupQueue[0];
            _hangupQueue = _hangupQueue.slice(1);

            var call = _callInProgress(handlerId);
            if (!call)
                continue;

            if (_hangupQueue.length > 0) {
                _hangupWaitingFor = handlerId;
                hangupTurn.restart();
            }
            call.hangup();
            return;
        }
    }

    onCallsRevisionChanged: {
        if (_hangupQueue.length > 0)
            Qt.callLater(_hangupNext);
    }

    // The call would not go: the rest still get their turn.
    Timer {
        id: hangupTurn
        interval: root._hangupTurnMs
        onTriggered: {
            root._hangupWaitingFor = "";
            root._hangupNext();
        }
    }

    function _cellularTransport() {
        return callTransports ? callTransports.cellularTransport : "com.palm.telephony";
    }

    function _dial(number, transport) {
        var target = transport || "";

        if (target.length > 0 && target !== _cellularTransport()) {
            var synergy = synergyTransports[target];
            if (synergy) {
                synergy.dial(number, _pendingVideo, true);
                _pendingVideo = false;
                return;
            }

            console.log("No driver for transport " + target + ", falling back to the modem");
        }

        // The nemo manager's defaultProviderId is the provider of its
        // modemPath, or its first provider while that is empty.
        if (modemPath !== "" && manager.modemPath !== undefined && manager.modemPath !== modemPath)
            manager.modemPath = modemPath;
        var provider = manager.defaultProviderId;
        if (!provider) {
            console.warn("No call provider for modem " + modemPath + ", cannot dial");
            return;
        }
        manager.dial(provider, number);
    }

    /**
     * Call control
     **/

    /// Puts the active call on hold and takes the held one, or answers a waiting
    /// call while holding the current one.
    function swap() {
        var waiting = incomingVoiceCall();
        if (waiting) {
            IncomingCallsService.setActionForCall(waiting.handlerId, IncomingCallsService.Accepted);
            waiting.answer();
            return;
        }

        // hold() on either call is oFono's SwapCalls, which swaps them all;
        // it has to be asked of a call that is not already in that state,
        // or the handler drops it as nothing to do.
        var call = currentCall();
        if (call && call.status === VoiceCall.STATUS_ACTIVE)
            call.hold(true);
        else
            resume();
    }

    /// Takes the held call back (SwapCalls with nothing active: AT+CHLD=2).
    function resume() {
        var held = heldVoiceCall();
        if (held) held.hold(false);
    }

    /**
     * A merge or split has gone to oFono and has not come back. It can take
     * a second, and takes one request at a time: a second tap meanwhile is
     * dropped here. The answer is the conference changing size or an error;
     * the timer is for a request that never gets either.
     */
    property bool callControlPending: false
    property int _callControlTurnMs: 5000

    function _startCallControl() {
        callControlPending = true;
        callControlTurn.restart();
    }

    onConferenceSizeChanged: callControlPending = false

    Timer {
        id: callControlTurn
        interval: root._callControlTurnMs
        onTriggered: root.callControlPending = false
    }

    /// Joins the active and held calls into a conference.
    function merge() {
        if (callControlPending)
            return;

        var call = currentCall();
        var held = heldVoiceCall();
        if (!call || !held) {
            console.log("Cannot merge: need one active and one held call");
            return;
        }
        _startCallControl();
        call.merge(held.handlerId);
    }

    /// Takes one participant back out of the conference into a private chat.
    function split(voiceCall) {
        if (callControlPending)
            return;

        var target = voiceCall && voiceCall.isMultiparty ? voiceCall : conferenceCall();
        if (target) {
            _startCallControl();
            target.split();
        }
    }

    /// Releases every held call; if a call is waiting, rejects it instead
    /// (3GPP 22.030 "0" in-call code).
    function releaseHeldOrReject() {
        var waiting = incomingVoiceCall();
        if (waiting) {
            IncomingCallsService.setActionForCall(waiting.handlerId, IncomingCallsService.Ignored);
            waiting.hangup();
            return;
        }

        callsWithStatus(VoiceCall.STATUS_HELD).forEach(function(call) { call.hangup(); });
    }

    /// Releases every active call and takes the held or waiting one
    /// (3GPP 22.030 "1").
    function releaseActiveAndAnswer() {
        callsWithStatus(VoiceCall.STATUS_ACTIVE).forEach(function(call) { call.hangup(); });

        var waiting = incomingVoiceCall();
        if (waiting) {
            IncomingCallsService.setActionForCall(waiting.handlerId, IncomingCallsService.Accepted);
            waiting.answer();
            return;
        }

        var held = heldVoiceCall();
        if (held) held.hold(false);
    }

    /// Releases the Nth call (3GPP 22.030 "1X"). The index is 1-based.
    function releaseCall(index) {
        var call = callAt(index - 1);
        if (call) call.hangup();
    }

    /// Splits the Nth call out of the conference (3GPP 22.030 "2X").
    function privateChat(index) {
        var call = callAt(index - 1);
        if (call) call.split();
    }

    function answer() {
        var incoming = incomingVoiceCall();
        if (!incoming) return;

        IncomingCallsService.setActionForCall(incoming.handlerId, IncomingCallsService.Accepted);
        incoming.answer();
    }

    /// Rejects a ringing call, or hangs up the active one if nothing is ringing.
    function reject() {
        var incoming = incomingVoiceCall();
        if (incoming) {
            IncomingCallsService.setActionForCall(incoming.handlerId, IncomingCallsService.Ignored);
            incoming.hangup();
            return;
        }

        var call = currentCall();
        if (call) call.hangup();
    }

    function sendDtmf(tones) {
        var call = currentCall();
        if (call) call.sendDtmf(tones);
    }

    /// Transfers the active call to `target` without answering it.
    function deflect(target) {
        var incoming = incomingVoiceCall();
        if (incoming) incoming.deflect(target);
    }

    function silenceRingtone() {
        manager.silenceRingtone();
    }

    /**
     * Call audio, from audiod.
     *
     * Not the nemo manager's setAudioMode()/setMuteMicrophone(): its playback
     * manager plugin hands those to org.maemo.Playback.Manager on the session
     * bus, which nothing on LuneOS provides, so the speaker and mute buttons
     * changed the button and nothing else. audiod is what switches the card
     * and its ports, and it also follows the headphone jack on its own - a
     * plug takes the call from the earpiece without anything here asking.
     *
     * Everything below mirrors audiod's getStatus, so the buttons show what
     * the hardware is actually doing.
     */
    property bool speakerMode: false
    property bool isMicrophoneMuted: false
    property bool headsetConnected: false
    property bool bluetoothAudio: false
    /// A hands-free Bluetooth headset is connected, so a call can go to it.
    property bool bluetoothCall: false
    /// The call is on that headset right now.
    property bool bluetoothCallActive: false

    /// The route in the names AudioRouteManager uses.
    readonly property string audioMode: speakerMode ? "ihf"
                                      : bluetoothCallActive ? "bt_sco"
                                      : headsetConnected ? "wired_headset"
                                      : "earpiece"

    /**
     * What audiod's setCallMode is asked for a route picked here. Earpiece
     * and wired headset are the same request, the handset: audiod sends it
     * to the jack when something is plugged in, and with a hands-free
     * headset connected "handset" is what keeps the call off the headset.
     * "default" leaves it to audiod: the jack or the headset, whichever was
     * connected last, else the earpiece.
     */
    function _callModeRequest(mode) {
        switch (mode) {
        case "ihf":    return { route: "speaker" };
        case "bt_sco": return { route: "bluetooth" };
        case "default": return { route: "default" };
        default:       return { route: "handset" };
        }
    }

    function setAudioMode(mode) {
        __lunaNextLS2Service.call("luna://org.webosports.service.audio/setCallMode",
                                  JSON.stringify(_callModeRequest(mode)),
                                  undefined, root.__setCallModeError);
    }

    function setMuteMicrophone(on) {
        __lunaNextLS2Service.call("luna://org.webosports.service.audio/setMicMute",
                                  JSON.stringify({ micMute: on }),
                                  undefined, function(message) {
                                      console.log("Problem when calling luna://org.webosports.service.audio/setMicMute : " + message);
                                  });
    }

    function __audioStatus(message) {
        var status = JSON.parse(message.payload);
        if (status.returnValue === false)
            return;
        speakerMode = status.speakerMode === true;
        isMicrophoneMuted = status.micMute === true;
        headsetConnected = status.headset === true;
        bluetoothAudio = status.bluetoothAudio === true;
        bluetoothCall = status.bluetoothCall === true;
        bluetoothCallActive = status.bluetoothCallActive === true;
    }

    /**
     * Audio
     **/

    function __setCallModeError(message) {
        console.log("Problem when calling luna://org.webosports.service.audio/setCallMode : " + message);
    }

    /**
     * audiod's inCall flag, and whether we have already told it so.
     *
     * This is global, latched state in another process: audiod keeps whatever
     * it was last told, and luna-displaymanager reads it back as
     * DisplayManager::isOnCall(). While it is set, every display-off lands in
     * DisplayStateOffOnCall, which reports itself to sleepd as "on" so a phone
     * held to the ear does not suspend mid-call. So a stale true is not a
     * cosmetic bug: the device can never suspend again, and nothing outside
     * audiod can clear it (the display API's "off" is a no-op in that state).
     * Measured on a PinePhone Pro 2026-09-22 - the flag had been set with no
     * call ever placed, and the phone had been 94% awake for 27 hours.
     *
     * Hence: send it only when it actually changes, and make sure it is
     * cleared on the way out.
     */
    property bool __callModeSet: false

    function __setCallMode(inCall, force) {
        if (inCall === __callModeSet && !force)
            return;
        __callModeSet = inCall;
        console.log("phone: telling audiod inCall=" + inCall);
        // A new call starts on the earpiece; speakerphone and a muted mic do
        // not carry over from the last one. Not on a forced resync: then the
        // call may already be up, with the speaker on for a reason.
        var request = { inCall: inCall };
        if (inCall && !force) {
            request.speakerMode = false;
            setMuteMicrophone(false);
        }
        __lunaNextLS2Service.call("luna://org.webosports.service.audio/setCallMode", JSON.stringify(request),
                                  undefined, root.__setCallModeError);
    }

    /**
     * Drive it from hasCellularCallInProgress rather than activeVoiceCall alone. The
     * manager unsets activeVoiceCall during a conference and briefly while
     * calls are swapped - the same reason currentCall() exists - and each of
     * those transitions used to send a spurious inCall:false, and on the way
     * back a true that no later event was guaranteed to undo. Held and
     * dialling calls count too: on hold the call must not drop out of the
     * voicecall profile, and while dialling the ringback comes through it.
     */
    onHasCellularCallInProgressChanged: __setCallMode(hasCellularCallInProgress)

    onActiveVoiceCallChanged: {
        // A queued post-dial string is sent as soon as its call goes active.
        if (activeVoiceCall)
            _flushPostDial(activeVoiceCall);
    }

    onHeldCallChanged: {
        if (!root.heldCall || root._dialNumberAfterHold.length === 0)
            return;

        var number = _dialNumberAfterHold;
        var transport = _dialTransportAfterHold;
        _dialNumberAfterHold = "";
        _dialTransportAfterHold = "";
        _pendingDialNumber = number;
        _dialAttemptedAt = Date.now();
        _dial(number, transport);
    }

    /**
     * Post-dial strings
     **/

    // A ',' pauses for a moment and keeps going; a ';' (or 'w') waits for the
    // user to confirm before sending the rest. Only the pause form is automatic.
    // oFono's SendTones takes the pause as 'p' (3 s each, TS 22.101 A.21) and
    // refuses ',', so a ',' goes out as a 'p' rather than not at all.
    function _flushPostDial(voiceCall) {
        var pending = _postDialStrings[voiceCall.handlerId];
        if (!pending || pending.length === 0)
            return;

        var waitIndex = pending.search(/[;w]/i);
        var toSend = (waitIndex < 0) ? pending : pending.slice(0, waitIndex);
        var remainder = (waitIndex < 0) ? "" : pending.slice(waitIndex + 1);

        var tones = toSend.replace(/,/g, "p");
        if (/[^pP]/.test(tones)) {
            console.log("Sending post-dial DTMF: " + tones);
            voiceCall.sendDtmf(tones);
        }

        _postDialStrings[voiceCall.handlerId] = remainder;
        if (remainder.length > 0)
            postDialWaiting(voiceCall, remainder);
    }

    /// The rest of a post-dial string needs the user to confirm before it is sent.
    signal postDialWaiting(var voiceCall, string remainder);

    /// Sends whatever is left of the post-dial string for `voiceCall`.
    function sendPendingPostDial(voiceCall) {
        _flushPostDial(voiceCall);
    }

    /*
     * The calls seen and not yet ended, by handler id: what endingCall() would
     * carry for each, kept up to date with every state it reports, and when it
     * went live.
     *
     * A call can leave the list without ever reporting STATUS_DISCONNECTED:
     * hung up at both ends at once, the row goes and its last state is
     * active. Ending calls only on that state left the call screen up with
     * no call behind it, the call out of the history and the window not put
     * back. Such a call is ended when it is found missing (_endVanishedCalls).
     */
    property var _liveCalls: ({})
    // Ended calls, so that one ended as missing is not ended again if its
    // disconnected state does come in after all.
    property var _endedCalls: ({})

    function _callRecord(voiceCall, isIncoming) {
        return {
            handlerId: voiceCall.handlerId,
            providerId: voiceCall.providerId,
            status: voiceCall.status,
            statusText: voiceCall.statusText,
            lineId:voiceCall.lineId,
            // the name the call carries (a meeting's title, a connector's
            // name for the far side), "" for a call that has none
            displayName: voiceCall.displayName || "",
            startedAt: voiceCall.startedAt,
            // The call counts in seconds, the call log in milliseconds.
            duration: (voiceCall.duration || 0) * 1000,
            isIncoming: isIncoming,
            isEmergency: voiceCall.isEmergency,
            isMultiparty: voiceCall.isMultiparty,
            isForwarded: voiceCall.isForwarded,
            isRemoteHeld: voiceCall.isRemoteHeld,
            isRemoteMultiparty: voiceCall.isRemoteMultiparty === true,
            // an internet call's end cause (SynergyCall), "" for a cellular one
            disconnectCause: voiceCall.disconnectCause || ""
        };
    }

    function _endCall(endedVoiceCall) {
        var handlerId = endedVoiceCall.handlerId;
        if (_endedCalls[handlerId])
            return;
        _endedCalls[handlerId] = true;
        var wentLive = _liveCalls[handlerId] ? _liveCalls[handlerId].liveSince > 0 : false;
        delete _liveCalls[handlerId];

        if (root.heldCall && root.heldCall.handlerId === handlerId)
            root.heldCall = null;
        delete _postDialStrings[handlerId];

        // A call that never connected and was not rejected by the user did
        // not "end", it failed to be placed, unless the user took it back.
        // Which of those, and whether a connected one dropped, the reason says.
        if (!endedVoiceCall.isIncoming && endedVoiceCall.duration === 0 && !wentLive &&
            IncomingCallsService.getActionForCall(handlerId) === IncomingCallsService.Missed) {
            _reportConnectorCause(endedVoiceCall);
            callEndClassifier.callEnded(endedVoiceCall, false);
        } else if (wentLive || endedVoiceCall.duration > 0) {
            _reportConnectorCause(endedVoiceCall);
            callEndClassifier.callEnded(endedVoiceCall, true);
        }

        root.endingCall(endedVoiceCall);
    }

    property alias _callEnds: callEndClassifier

    // An internet call's connector says why it ended (SynergyCall's
    // disconnectCause); that stands in for the reason oFono gives a cellular
    // call. Reported just before the end, so the classifier need not wait.
    function _reportConnectorCause(endedVoiceCall) {
        var reason = callEndClassifier.connectorReason(endedVoiceCall.disconnectCause);
        if (reason.length > 0)
            callEndClassifier.reasonReported(endedVoiceCall.lineId, reason);
    }

    CallEndClassifier {
        id: callEndClassifier
        reasonsAvailable: callEndReasons.status === Loader.Ready
        onFailed: (call) => root.dialFailed(call.lineId, "callfailed")
        onNotTaken: (call, reason) => root.callNotTaken(call.lineId, reason)
        onDropped: (call, reason) => root.callDropped(call, reason)
        onEnded: (call) => root.callEnded(call)
    }

    Loader {
        id: callEndReasons
        source: "CallEndReasons.qml"
    }

    Connections {
        target: callEndReasons.item
        function onReasonReported(lineId, reason) {
            callEndClassifier.reasonReported(lineId, reason);
        }
    }

    /// Ends every call we saw that is no longer in the list.
    function _endVanishedCalls() {
        var listed = {};
        allCallsList.forEach(function(call) { listed[call.handlerId] = true; });

        for (var handlerId in _liveCalls) {
            if (listed[handlerId])
                continue;

            var live = _liveCalls[handlerId];
            var ended = live.record;
            console.log("Call " + ended.lineId + " went away without disconnecting; ending it");
            ended.status = VoiceCall.STATUS_DISCONNECTED;
            ended.statusText = "disconnected";
            ended.isIncoming = IncomingCallsService.wasIncoming(handlerId, ended.isIncoming);
            // The handler is gone, and its duration stopped with the last
            // state it reported: count from when it went live instead.
            if (live.liveSince > 0)
                ended.duration = Math.max(ended.duration, Date.now() - live.liveSince);
            _endCall(ended);
        }
    }

    function _updateState(voiceCall, isIncoming) {
        console.log("Currently we have " + manager.voiceCalls.count + " calls");

        // Let the derived call-list properties know something moved.
        callsRevision = callsRevision + 1;

        console.log("Looking at call " + voiceCall.lineId + " with state " + voiceCall.statusText + " "
                    + voiceCall.status);

        if (voiceCall.status !== VoiceCall.STATUS_NULL
                && voiceCall.status !== VoiceCall.STATUS_DISCONNECTED
                && !_endedCalls[voiceCall.handlerId]) {
            var known = _liveCalls[voiceCall.handlerId];
            var liveSince = known ? known.liveSince : 0;
            if (!liveSince && voiceCall.status === VoiceCall.STATUS_ACTIVE)
                liveSince = Date.now();
            _liveCalls[voiceCall.handlerId] = { record: _callRecord(voiceCall, isIncoming),
                                                liveSince: liveSince };
        }

        switch (voiceCall.status) {
        case VoiceCall.STATUS_ACTIVE:
            IncomingCallsService.callWentLive(voiceCall.handlerId);
            if (root.heldCall && root.heldCall.handlerId === voiceCall.handlerId)
                root.heldCall = null;
            root.activeCall(voiceCall);
            _flushPostDial(voiceCall);
            break;
        case VoiceCall.STATUS_DIALING:
        case VoiceCall.STATUS_ALERTING:
            IncomingCallsService.setIncomingForCall(voiceCall.handlerId, false);
            root.outgoingCall(voiceCall);
            break;
        case VoiceCall.STATUS_INCOMING:
        case VoiceCall.STATUS_WAITING:
            IncomingCallsService.setIncomingForCall(voiceCall.handlerId, true);
            root.incomingCall(voiceCall);
            break;
        case VoiceCall.STATUS_HELD:
            root.heldCall = voiceCall;
            break;
        case VoiceCall.STATUS_DISCONNECTED:
            /*
             * Which way the call went, from the states it actually passed
             * through rather than from what it said about itself when the row
             * first appeared. isIncoming is read the instant the handler is
             * inserted, before the call has settled, and a call we placed that
             * reads as incoming there is filed as one the user missed.
             */
            isIncoming = IncomingCallsService.wasIncoming(voiceCall.handlerId, isIncoming);

            // the voicecall object is soon to be destroyed, so save its state before sending the signal
            _endCall(_callRecord(voiceCall, isIncoming));
            break;
        case VoiceCall.STATUS_NULL:
            root.resetCall(voiceCall);
            break;
        }
    }

    Connections {
        target: calls
        function onRowsRemoved(parent, first, last) {
            root.callsRevision = root.callsRevision + 1;
            root._endVanishedCalls();
        }
        function onRowsInserted(parent, first, last) {
            root.callsRevision = root.callsRevision + 1;
            for(var i=first;i<=last;++i) {
                var object = calls.instance(i);
                addStatusObserver(object);

                // Attach the post-dial string queued by the dial() that created
                // this call, now that we know which handler it landed on.
                if (!object.isIncoming && root._pendingPostDial.length > 0) {
                    root._postDialStrings[object.handlerId] = root._pendingPostDial;
                    root._pendingPostDial = "";
                }
                if (!object.isIncoming)
                    root._pendingDialNumber = "";

                _updateState(object, object.isIncoming); // initialize the state
            }
        }
        function addStatusObserver(object) {
            console.log("Adding status observer for " + object);
            var isIncoming=object.isIncoming; // memorize the incoming status asap
            object.statusChanged.connect( function() { _updateState(object, isIncoming) } );
        }
    }

    /**
     * Synergy transports
     *
     * One driver per non-cellular calling account, rebuilt whenever the account
     * list changes so installing or removing a connector takes effect without a
     * restart. Their calls are observed exactly like the modem's.
     */
    Instantiator {
        model: callTransports ? callTransports.voipTransportIds() : []

        delegate: SynergyTransport {
            required property var modelData

            transportId: modelData
            implementation: root.callTransports.implementationFor(modelData)

            onCallAdded: (call) => {
                console.log("Synergy call added on " + transportId + ": " + call.lineId);
                call.statusChanged.connect(function() { root._updateState(call, call.isIncoming); });
                call.videoRequested.connect(function() { root.videoRequested(call); });
                call.showsVideoChanged.connect(function() { root.callVideoChanged(call); });

                if (!call.isIncoming && root._pendingPostDial.length > 0) {
                    root._postDialStrings[call.handlerId] = root._pendingPostDial;
                    root._pendingPostDial = "";
                }
                if (!call.isIncoming)
                    root._pendingDialNumber = "";

                root.callsRevision = root.callsRevision + 1;
                root._updateState(call, call.isIncoming);
            }

            onCallRemoved: (call) => {
                root.callsRevision = root.callsRevision + 1;
                root._endVanishedCalls();
            }

            onCallsChanged: {
                root.callsRevision = root.callsRevision + 1;
                root._endVanishedCalls();
            }

            onDialFailed: (address, reason) => root.dialFailed(address, reason)

            Component.onCompleted: {
                var registry = root.synergyTransports;
                registry[transportId] = this;
                root.synergyTransports = registry;
                root.callsRevision = root.callsRevision + 1;
            }
            Component.onDestruction: {
                var registry = root.synergyTransports;
                delete registry[transportId];
                root.synergyTransports = registry;
                root.callsRevision = root.callsRevision + 1;
            }
        }
    }

    Connections {
        target: manager

        /*
         * The call manager reports every error it meets, most of them nothing
         * to do with us -- the modem losing service, a provider complaining
         * while the phone sits idle. Only an error arriving while we are
         * actually placing a call means that call failed; announcing the rest
         * puts "No service" in front of someone who is not even dialling.
         */
        function onError(message) {
            console.log("VoiceCallManager error: " + message);

            if (root._reportCallControlError(message))
                return;

            if (root._pendingDialNumber.length === 0 ||
                Date.now() - root._dialAttemptedAt > root._dialInFlightMs) {
                console.log("  ... not ours: pending='" + root._pendingDialNumber +
                            "' age=" + (Date.now() - root._dialAttemptedAt) + "ms");
                return;
            }

            console.log("DIALFAIL from the call manager while dialling " + root._pendingDialNumber);

            root.dialFailed(root._pendingDialNumber, _reasonFromError(message));
            root._pendingDialNumber = "";
            root._pendingPostDial = "";
        }
    }

    /*
     * The oFono provider starts a merge's or a split's errors with the oFono
     * method. InProgress is oFono busy with something else: not worth saying,
     * but this request is over all the same.
     */
    function _reportCallControlError(message) {
        var text = String(message);
        var isMerge = text.indexOf("CreateMultiparty:") === 0;
        if (!isMerge && text.indexOf("PrivateChat:") !== 0)
            return false;

        callControlPending = false;
        if (text.indexOf("org.ofono.Error.InProgress") < 0)
            root.callControlFailed(isMerge ? CallMessages.conferenceFailed : CallMessages.extractFailed);
        return true;
    }

    // The manager reports errors as free text; map the ones we recognise onto
    // the reason keys CallMessages.dialFailure uses.
    function _reasonFromError(message) {
        var text = String(message).toLowerCase();
        if (text.indexOf("no service") >= 0 || text.indexOf("not registered") >= 0) return "noservice";
        if (text.indexOf("airplane") >= 0 || text.indexOf("offline") >= 0) return "airplanemodeon";
        if (text.indexOf("emergency") >= 0) return "emergencyonly";
        if (text.indexOf("fdn") >= 0 || text.indexOf("fixed dialing") >= 0) return "invalidnumber";
        if (text.indexOf("pin") >= 0) return "pinrequired";
        if (text.indexOf("puk") >= 0) return "pukrequired";
        if (text.indexOf("busy") >= 0 || text.indexOf("no free") >= 0) return "nofreelines";
        return "callfailed";
    }

    Component.onCompleted: {
        // Sync audiod to reality on every launch, whatever it currently holds.
        // onDestruction below cannot run if we were killed rather than closed,
        // so a previous instance may have left the flag set with no call in
        // progress - and once set, nothing else in the system can clear it.
        // Forced, because our own __callModeSet starts false and would
        // otherwise suppress the very call that repairs a stale true.
        // If a call really is up (we were restarted mid-call) this sends true,
        // and if calls have not been enumerated yet the hasCellularCallInProgress
        // handler sends it as soon as they are.
        __setCallMode(hasCellularCallInProgress, true);
        __subscribeAudioStatus();

        // audiod can go away and come back - a crash, an update - and a new
        // one starts with no call, so a call in progress would lose its audio,
        // and our subscription to its status is gone with the old one: the
        // speaker and mute buttons would keep showing whatever it last said.
        __lunaNextLS2Service.subscribe("luna://com.webos.service.bus/signal/registerServerStatus",
                                       JSON.stringify({ serviceName: "org.webosports.service.audio" }),
                                       root.__audiodServerStatus,
                                       function(message) {
                                           console.log("Cannot watch audiod: " + message);
                                       });
    }

    property QtObject __audioStatusCall: null
    property bool __audiodWasDown: false

    // What the call audio is actually doing - speaker, mute, headphones.
    function __subscribeAudioStatus() {
        if (__audioStatusCall)
            __audioStatusCall.cancel();
        __audioStatusCall = __lunaNextLS2Service.subscribe("luna://org.webosports.service.audio/getStatus",
                                                           JSON.stringify({ subscribe: true }),
                                                           root.__audioStatus,
                                                           function(message) {
                                                               console.log("No audio status from audiod: " + message);
                                                           });
    }

    function __audiodServerStatus(message) {
        var status = JSON.parse(message.payload);
        if (status.connected === false) {
            __audiodWasDown = true;
            return;
        }
        if (status.connected !== true || !__audiodWasDown)
            return;
        // A new audiod: tell it about the call, forced, since it remembers
        // nothing, and listen to it rather than to the one that went away.
        __audiodWasDown = false;
        console.log("phone: audiod is back, resyncing inCall=" + hasCellularCallInProgress);
        __setCallMode(hasCellularCallInProgress, true);
        __subscribeAudioStatus();
    }

    /**
     * Closing the app ends our ability to correct the flag, so hand it back
     * first. Without this the app could be closed during a call - or with the
     * flag set by any transition we did not see the other half of - and audiod
     * would keep the device awake for ever.
     */
    Component.onDestruction: {
        if (__callModeSet) {
            console.log("phone: app going away with inCall set, clearing it");
            __setCallMode(false);
        }
    }
    SystemPreferences {
        clientName: "org.webosports.app.phone"
        keys: ["region"]
        onUpdated: (response) => _getPreferencesSuccess(response)
        onError: (message) => _getPreferencesFailure(message)
    }

    function _getPreferencesSuccess(response) {
        if (response.region && response.region.countryCode) {
            countryCode = response.region.countryCode;
            console.log("phone: set current country code to: " + response.region.countryCode);
        }
    }
    function _getPreferencesFailure(message) {
        console.log("No region found, default to US: " + message);
        countryCode = 'US'
        console.log("phone: set current country code to: " + countryCode);
    }
}
