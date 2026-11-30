/*
 * Copyright (C) 2026 Herman van Hazendonk <github.com@herrie.org>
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
import QtTest 1.2

import org.nemomobile.voicecall 1.0

import "../qml/views"
import "../qml/services"
import "../qml/model"
import "../qml/services/IncomingCallsService.js" as IncomingCallsService

/**
 * What the call screens make of a call that changes state without the
 * phone app's own buttons: answered by a headset, a car kit or another
 * modem client, or a waiting call taken with hold and answer.
 *
 * - the call counts as answered, not missed;
 * - the incoming strip goes once the call stops ringing;
 * - a call line shows no label for a provider the registry does not know;
 * - a cellular call over IMS shows "VoLTE", for as long as it is, and
 *   "VoWiFi" while that IMS goes over Wi-Fi.
 */
Item {
    id: root
    width: 480
    height: 800

    TestCase {
        name: "CallState"
        when: windowShown

        PhoneUiTheme { id: theme }

        Component {
            id: callComponent
            QtObject {
                property string handlerId: ""
                property string providerId: "ofono/phonesim"
                property string lineId: "5550100"
                property int status: VoiceCall.STATUS_NULL
                property string statusText: ""
                property bool isIncoming: true
                property bool isMultiparty: false
                property int duration: 0
                function answer() { status = VoiceCall.STATUS_ACTIVE; }
                function hangup() { status = VoiceCall.STATUS_DISCONNECTED; }
            }
        }
        Component {
            id: imsCallComponent
            QtObject {
                property string handlerId: "ims"
                property string providerId: "ofono-/ril_0"
                property string lineId: "5550100"
                property int status: VoiceCall.STATUS_ACTIVE
                property bool isIncoming: false
                property bool isMultiparty: false
                property bool isIms: true
                property string bearer: ""
                property int duration: 0
            }
        }
        Component {
            id: wrapperComponent
            VoiceCallMgrWrapper {}
        }
        Component {
            id: alertComponent
            IncomingCallAlert {}
        }
        Component {
            id: lineComponent
            CallLineDelegate { width: 480 }
        }
        Component {
            id: transportsComponent
            CallTransports {}
        }

        function makeCall(handlerId, status) {
            var call = createTemporaryObject(callComponent, root,
                                             { handlerId: handlerId, status: status });
            verify(call !== null, "the call did not load");
            return call;
        }

        // --- answered, however it was answered ---

        function test_incomingCallThatWentLiveWasAnswered() {
            IncomingCallsService.setIncomingForCall("in-1", true);
            IncomingCallsService.callWentLive("in-1");
            compare(IncomingCallsService.getActionForCall("in-1"), IncomingCallsService.Accepted);
        }

        function test_outgoingCallIsNotMarkedAnswered() {
            IncomingCallsService.setIncomingForCall("out-1", false);
            IncomingCallsService.callWentLive("out-1");
            // Never registered as an action: the default, for an incoming
            // call that ended untouched.
            compare(IncomingCallsService.getActionForCall("out-1"), IncomingCallsService.Missed);
        }

        function test_callOfUnknownDirectionIsLeftAlone() {
            IncomingCallsService.callWentLive("unknown-1");
            compare(IncomingCallsService.getActionForCall("unknown-1"), IncomingCallsService.Missed);
        }

        function test_wrapperRecordsAnAnswerItDidNotMake() {
            var wrapper = createTemporaryObject(wrapperComponent, root);
            verify(wrapper !== null, "the wrapper did not load");

            var call = makeCall("headset-1", VoiceCall.STATUS_INCOMING);
            wrapper._updateState(call, true);
            compare(IncomingCallsService.getActionForCall("headset-1"), IncomingCallsService.Missed);

            // Answered by a headset button: oFono reports it active.
            call.status = VoiceCall.STATUS_ACTIVE;
            wrapper._updateState(call, true);
            compare(IncomingCallsService.getActionForCall("headset-1"), IncomingCallsService.Accepted);
        }

        function test_wrapperStillMissesACallThatRangOut() {
            var wrapper = createTemporaryObject(wrapperComponent, root);
            var call = makeCall("rangout-1", VoiceCall.STATUS_INCOMING);
            wrapper._updateState(call, true);
            call.status = VoiceCall.STATUS_DISCONNECTED;
            wrapper._updateState(call, true);
            compare(IncomingCallsService.getActionForCall("rangout-1"), IncomingCallsService.Missed);
        }

        // --- a call that goes without disconnecting ---

        SignalSpy { id: endingSpy; signalName: "endingCall" }

        function makeWrapperWithSpy() {
            var wrapper = createTemporaryObject(wrapperComponent, root);
            verify(wrapper !== null, "the wrapper did not load");
            endingSpy.clear();
            endingSpy.target = wrapper;
            return wrapper;
        }

        // Stands in for a transport whose list the call is still in.
        function listCalls(wrapper, calls) {
            wrapper.synergyTransports = { "test": { calls: calls } };
            wrapper.callsRevision = wrapper.callsRevision + 1;
        }

        function test_aCallThatVanishesWhileActiveIsEnded() {
            var wrapper = makeWrapperWithSpy();
            var call = makeCall("vanish-1", VoiceCall.STATUS_INCOMING);
            listCalls(wrapper, [call]);
            wrapper._updateState(call, true);
            call.status = VoiceCall.STATUS_ACTIVE;
            wrapper._updateState(call, true);

            // Both ends hung up at once: the row goes, still active.
            listCalls(wrapper, []);
            wrapper._endVanishedCalls();

            compare(endingSpy.count, 1);
            var ended = endingSpy.signalArguments[0][0];
            compare(ended.handlerId, "vanish-1");
            compare(ended.lineId, "5550100");
            compare(ended.status, VoiceCall.STATUS_DISCONNECTED);
            verify(ended.isIncoming);
        }

        // The call counts in seconds, the call log in milliseconds.
        function test_anEndedCallIsLoggedInMilliseconds() {
            var wrapper = makeWrapperWithSpy();
            var call = makeCall("timed-1", VoiceCall.STATUS_ACTIVE);
            call.duration = 14;
            listCalls(wrapper, [call]);
            wrapper._updateState(call, true);
            call.status = VoiceCall.STATUS_DISCONNECTED;
            wrapper._updateState(call, true);

            compare(endingSpy.count, 1);
            compare(endingSpy.signalArguments[0][0].duration, 14000);
        }

        function test_aCallStillListedIsNotEnded() {
            var wrapper = makeWrapperWithSpy();
            var call = makeCall("listed-1", VoiceCall.STATUS_ACTIVE);
            listCalls(wrapper, [call]);
            wrapper._updateState(call, true);
            wrapper._endVanishedCalls();
            compare(endingSpy.count, 0);
        }

        function test_aLateDisconnectDoesNotEndTheCallTwice() {
            var wrapper = makeWrapperWithSpy();
            var call = makeCall("late-1", VoiceCall.STATUS_ACTIVE);
            listCalls(wrapper, [call]);
            wrapper._updateState(call, true);
            listCalls(wrapper, []);
            wrapper._endVanishedCalls();

            call.status = VoiceCall.STATUS_DISCONNECTED;
            wrapper._updateState(call, true);
            compare(endingSpy.count, 1);
        }

        function test_aDisconnectedCallIsNotEndedAgainWhenItsRowGoes() {
            var wrapper = makeWrapperWithSpy();
            var call = makeCall("normal-1", VoiceCall.STATUS_ACTIVE);
            listCalls(wrapper, [call]);
            wrapper._updateState(call, true);
            call.status = VoiceCall.STATUS_DISCONNECTED;
            wrapper._updateState(call, true);
            listCalls(wrapper, []);
            wrapper._endVanishedCalls();
            compare(endingSpy.count, 1);
        }

        // --- what audiod hears ---

        function test_aSynergyCallIsInProgressButNotACellularOne() {
            var wrapper = makeWrapperWithSpy();
            var call = makeCall("whatsapp-1", VoiceCall.STATUS_ACTIVE);
            call.providerId = "com.palm.whatsapp";
            listCalls(wrapper, [call]);
            // The call screens follow it...
            verify(wrapper.hasCallInProgress);
            // ...but audiod must not put the modem's voice path on for it:
            // its connector plays and records on the normal audio path.
            verify(!wrapper.hasCellularCallInProgress);
        }

        function test_aRingingSynergyCallIsNotInProgress() {
            var wrapper = makeWrapperWithSpy();
            var call = makeCall("whatsapp-2", VoiceCall.STATUS_INCOMING);
            listCalls(wrapper, [call]);
            verify(!wrapper.hasCallInProgress);
        }

        Component {
            id: synergyCallComponent
            SynergyCall {}
        }
        SignalSpy { id: controlSpy; signalName: "callControlRequested" }

        function test_aSynergyCallIsHungUpWithDisconnect() {
            var call = createTemporaryObject(synergyCallComponent, root,
                                             { transport: "com.palm.whatsapp", callId: "wa-1" });
            verify(call !== null, "the call did not load");
            controlSpy.clear();
            controlSpy.target = call;
            call.hangup();
            compare(controlSpy.count, 1);
            // What the connectors implement; "hangup" is not a method there.
            compare(controlSpy.signalArguments[0][0], "disconnect");
            compare(controlSpy.signalArguments[0][1].id, "wa-1");
        }

        // --- the strip follows its call ---

        function showAlertFor(call) {
            var alert = createTemporaryObject(alertComponent, root, { appTheme: theme });
            verify(alert !== null, "the alert did not load");
            alert.voiceCall = call;
            alert.show();
            verify(alert.visible);
            return alert;
        }

        function test_stripGoesWhenTheCallIsAnsweredElsewhere() {
            var call = makeCall("strip-1", VoiceCall.STATUS_INCOMING);
            var alert = showAlertFor(call);
            call.status = VoiceCall.STATUS_ACTIVE;
            verify(!alert.visible, "the strip stayed up over an answered call");
            compare(alert.voiceCall, null);
        }

        function test_stripGoesWhenTheCallerHangsUp() {
            var call = makeCall("strip-2", VoiceCall.STATUS_INCOMING);
            var alert = showAlertFor(call);
            call.status = VoiceCall.STATUS_DISCONNECTED;
            verify(!alert.visible);
        }

        function test_stripGoesWhenAWaitingCallIsTaken() {
            var call = makeCall("strip-3", VoiceCall.STATUS_WAITING);
            var alert = showAlertFor(call);
            call.status = VoiceCall.STATUS_ACTIVE;
            verify(!alert.visible);
        }

        function test_stripStaysWhileTheCallRings() {
            var call = makeCall("strip-4", VoiceCall.STATUS_INCOMING);
            var alert = showAlertFor(call);
            // Incoming turning into waiting - another call went live first -
            // is still a call to answer.
            call.status = VoiceCall.STATUS_WAITING;
            verify(alert.visible);
            compare(alert.voiceCall, call);
        }

        // --- the strip is shown afresh when the shell never takes it up ---

        function presentAlertFor(call) {
            var alert = createTemporaryObject(alertComponent, root, { appTheme: theme });
            verify(alert !== null, "the alert did not load");
            alert.present(call);
            verify(alert.visible);
            compare(alert.voiceCall, call);
            return alert;
        }

        function findTimer(alert) {
            var kids = alert.data || [];
            for (var i = 0; i < kids.length; ++i)
                if (kids[i].objectName === "drawWatch")
                    return kids[i];
            return null;
        }

        function test_aDrawnStripIsLeftAlone() {
            var alert = presentAlertFor(makeCall("draw-1", VoiceCall.STATUS_INCOMING));
            tryVerify(function() { return alert._drawn; }, 3000, "the strip never drew a frame");
            var changes = [];
            alert.visibleChanged.connect(function() { changes.push(alert.visible); });
            alert._checkDrawn();
            compare(changes, []);
            compare(alert._reshows, 0);
        }

        // The window the shell never configured: no frame comes. Stood in for
        // by marking it undrawn after the fact, as the offscreen test platform
        // draws everything it is given.
        function test_anUndrawnStripIsShownAfreshTwiceAtMost() {
            var call = makeCall("draw-2", VoiceCall.STATUS_INCOMING);
            var alert = presentAlertFor(call);
            tryVerify(function() { return alert._drawn; }, 3000);
            alert._drawn = false;
            var changes = [];
            alert.visibleChanged.connect(function() { changes.push(alert.visible); });
            alert._checkDrawn();
            compare(changes, [false, true], "hidden, then shown again");
            compare(alert.voiceCall, call, "still the call it is for");
            verify(findTimer(alert).running, "not watched again");
            alert._drawn = false;
            alert._checkDrawn();
            alert._drawn = false;
            alert._checkDrawn();
            compare(alert._reshows, alert.maxReshows);
            compare(changes, [false, true, false, true], "shown afresh more than maxReshows times");
            verify(alert.visible, "given up on by hiding it");
        }

        function test_aDismissedStripIsNotBroughtBack() {
            var alert = presentAlertFor(makeCall("draw-3", VoiceCall.STATUS_INCOMING));
            alert.dismiss();
            verify(!findTimer(alert).running, "still watching a dismissed strip");
            alert._drawn = false;
            alert._checkDrawn();
            verify(!alert.visible, "a dismissed strip came back");
        }

        // Hidden some other way than dismiss() - the shell closing it - is
        // not a strip to bring back either.
        function test_aHiddenStripIsNotBroughtBack() {
            var alert = presentAlertFor(makeCall("draw-6", VoiceCall.STATUS_INCOMING));
            alert.hide();
            alert._drawn = false;
            alert._checkDrawn();
            verify(!alert.visible, "a hidden strip came back");
        }

        function test_presentingAgainStartsAfresh() {
            var alert = presentAlertFor(makeCall("draw-4", VoiceCall.STATUS_INCOMING));
            alert._reshows = alert.maxReshows;
            var second = makeCall("draw-5", VoiceCall.STATUS_INCOMING);
            alert.present(second);
            compare(alert._reshows, 0);
            compare(alert.voiceCall, second);
            verify(alert.visible);
        }

        // --- labels ---

        function test_callLineHasNoLabelForAnUnknownProvider() {
            var transports = createTemporaryObject(transportsComponent, root);
            verify(transports !== null, "the transport registry did not load");
            var call = makeCall("label-1", VoiceCall.STATUS_ACTIVE);
            var line = createTemporaryObject(lineComponent, root,
                                             { voiceCall: call, callTransports: transports, appTheme: theme });
            verify(line !== null, "the call line did not load");
            compare(line.serviceLabel, "");
        }

        function makeLine(call, imsVoice, imsWifi) {
            var transports = createTemporaryObject(transportsComponent, root);
            verify(transports !== null, "the transport registry did not load");
            var line = createTemporaryObject(lineComponent, root,
                                             { voiceCall: call, callTransports: transports,
                                               appTheme: theme, imsVoice: imsVoice,
                                               imsWifi: imsWifi === true });
            verify(line !== null, "the call line did not load");
            return line;
        }

        function test_imsCallIsVoLTE() {
            var call = createTemporaryObject(imsCallComponent, root);
            var line = makeLine(call, false);
            compare(line.serviceLabel, "VoLTE");

            // Handed over to the circuit-switched network (SRVCC)
            call.isIms = false;
            compare(line.serviceLabel, "");
        }

        // IMS over Wi-Fi: the same call says VoWiFi, and VoLTE again once
        // IMS has moved back to LTE.
        function test_imsCallOverWifiIsVoWiFi() {
            var call = createTemporaryObject(imsCallComponent, root);
            var line = makeLine(call, true, true);
            compare(line.serviceLabel, "VoWiFi");

            line.imsWifi = false;
            compare(line.serviceLabel, "VoLTE");

            // Wi-Fi says nothing about a call that went circuit-switched
            line.imsWifi = true;
            call.isIms = false;
            compare(line.serviceLabel, "");
        }

        // The call's own bearer wins over the modem-wide imsWifi.
        function test_callBearerDecidesWifi() {
            var call = createTemporaryObject(imsCallComponent, root, { bearer: "iwlan" });
            var line = makeLine(call, true, false);
            compare(line.serviceLabel, "VoWiFi");

            // Handed over from Wi-Fi to LTE
            call.bearer = "cellular";
            line.imsWifi = true;
            compare(line.serviceLabel, "VoLTE");

            // An unknown bearer leaves it to imsWifi
            call.bearer = "unknown";
            compare(line.serviceLabel, "VoWiFi");
            line.imsWifi = false;
            compare(line.serviceLabel, "VoLTE");

            // Not IMS: no label, whatever the bearer
            call.bearer = "iwlan";
            call.isIms = false;
            compare(line.serviceLabel, "");
        }

        function test_registrationOverWifiWithoutTheCallsFlag() {
            var call = makeCall("label-4", VoiceCall.STATUS_ACTIVE);
            compare(makeLine(call, true, true).serviceLabel, "VoWiFi");
            compare(makeLine(call, false, true).serviceLabel, "");
        }

        function test_synergyCallOverWifiIsNotVoWiFi() {
            var call = makeCall("label-5", VoiceCall.STATUS_ACTIVE);
            call.providerId = "com.example.unknown";
            compare(makeLine(call, true, true).serviceLabel, "");
        }

        // The modem stays registered with IMS while a call falls back to
        // the circuit-switched network; the call's own flag wins.
        function test_circuitSwitchedCallIsNotVoLTE() {
            var call = createTemporaryObject(imsCallComponent, root, { isIms: false });
            compare(makeLine(call, true).serviceLabel, "");
        }

        // A voicecall without isIms: the modem's IMS registration decides.
        function test_registrationDecidesWithoutTheCallsFlag() {
            var call = makeCall("label-2", VoiceCall.STATUS_ACTIVE);
            compare(makeLine(call, true).serviceLabel, "VoLTE");
            compare(makeLine(call, false).serviceLabel, "");
        }

        function test_conferenceIsNotLabelled() {
            var call = createTemporaryObject(imsCallComponent, root, { isMultiparty: true });
            var line = makeLine(call, true);
            line.conference = true;
            compare(line.serviceLabel, "");
        }

        // A Synergy call has no isIms; the modem's IMS registration is not
        // about it.
        function test_synergyCallIsNotVoLTE() {
            var call = makeCall("label-3", VoiceCall.STATUS_ACTIVE);
            call.providerId = "com.example.unknown";
            compare(makeLine(call, true).serviceLabel, "");
        }
    }
}
