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
import QtQuick.Window 2.2
import QtTest 1.2

import org.nemomobile.voicecall 1.0

import "../qml/model"
import "../qml/views"
import "../qml/services"
import "../qml/services/PhoneNumberUtils.js" as PhoneNumberUtils
import "fakes"

/**
 * A call that ends the ordinary way, as 2.2.4 showed it: the call screen
 * stays a second saying "Ended" (ActiveCall.DISCONNECTED_WAIT, LineState),
 * and a call that ended while the user was not looking at it gets a "Call
 * with <name> ended" banner (CallSynergizer.announceDisconnectNormal). Before
 * this the screen went at once and nothing said the other side had hung up.
 */
Item {
    id: root
    width: 480
    height: 800

    PhoneUiTheme { id: theme }

    Component { id: classifierComponent; CallEndClassifier { waitMs: 100 } }
    Component { id: networkComponent; FakeCallNetwork {} }
    Component { id: wrapperComponent; VoiceCallMgrWrapper {} }
    Component { id: windowComponent; PhoneWindow {} }
    Component { id: otherComponent; Window { width: 100; height: 100; visible: true } }

    // The toast is not posted, only kept: there is no notification service here.
    Component {
        id: managerComponent
        NotificationManager {
            property var posted: []
            property var icons: []
            function _createToast(message, launchParams, overrides) {
                var list = posted.slice();
                list.push(message);
                posted = list;
                var shown = icons.slice();
                shown.push(overrides && overrides.iconUrl ? overrides.iconUrl : "");
                icons = shown;
                return { message: message };
            }
        }
    }

    // The entry that leads back to a call: kept, and its id given when the
    // test says so, as the notification service answers later.
    Component {
        id: returnComponent
        NotificationManager {
            returnToCallDelayMs: 30
            property var entries: []
            property var closed: []
            property var giveId: null
            callTransports: QtObject {
                function transportFor(id) {
                    return id === "type_teams" ? { icon: "/small.png", bannerIcon: "/teams.png" } : null;
                }
            }
            function _createToast(message, launchParams, overrides, posted) {
                entries = entries.concat([ { message: message, title: overrides.title,
                                             icon: overrides.iconUrl || "",
                                             action: launchParams.params.action } ]);
                giveId = posted;
                return {};
            }
            function _closeToast(toastId) { closed = closed.concat([ toastId ]); }
        }
    }

    // Records shaped as the device hands them out (see tst_contactlookup).
    Component { id: variantHolder; Item {} }
    function asOnDevice(row) {
        var holder = variantHolder.createObject(root);
        holder.Drag.mimeData = { "record": row };
        return holder.Drag.mimeData.record;
    }
    Component {
        id: contactsComponent
        ContactsModel {
            id: deviceContacts
            function get(index) {
                return root.asOnDevice(deviceContacts._rows[index]);
            }
        }
    }

    TestCase {
        name: "CallEnded"
        when: windowShown

        SignalSpy { id: endedSpy; signalName: "ended" }
        SignalSpy { id: droppedSpy; signalName: "dropped" }
        SignalSpy { id: failedSpy; signalName: "failed" }
        SignalSpy { id: wrapperEndedSpy; signalName: "callEnded" }

        property int serial: 0

        function classifier() {
            var made = createTemporaryObject(classifierComponent, root);
            endedSpy.clear(); endedSpy.target = made;
            droppedSpy.clear(); droppedSpy.target = made;
            failedSpy.clear(); failedSpy.target = made;
            return made;
        }

        function call() {
            serial = serial + 1;
            return { lineId: "+3161234560" + serial, isMultiparty: false };
        }

        // --- which ends are ordinary -------------------------------------

        function test_theOtherSideHangingUpIsAnOrdinaryEnd() {
            var c = classifier(); var ended = call();
            c.callEnded(ended, true);
            c.reasonReported(ended.lineId, "remote");
            compare(endedSpy.count, 1);
            compare(droppedSpy.count, 0);
            compare(endedSpy.signalArguments[0][0], ended);
        }

        function test_usHangingUpIsAnOrdinaryEnd() {
            var c = classifier(); var ended = call();
            c.reasonReported(ended.lineId, "local");
            c.callEnded(ended, true);
            compare(endedSpy.count, 1);
        }

        function test_aDropIsNotAnOrdinaryEnd() {
            var c = classifier(); var ended = call();
            c.callEnded(ended, true);
            c.reasonReported(ended.lineId, "network");
            compare(droppedSpy.count, 1);
            compare(endedSpy.count, 0);
        }

        /// No reason is never a drop (CallEndClassifier), so it is an end.
        function test_aConnectedCallWithoutAReasonEnded() {
            var c = classifier(); var ended = call();
            c.callEnded(ended, true);
            tryCompare(endedSpy, "count", 1, 1000);
            compare(droppedSpy.count, 0);
        }

        /// A call we took back while it rang out: 2.2.4 announced it too.
        function test_aCallWeTookBackEnded() {
            var c = classifier(); var ended = call();
            c.callEnded(ended, false);
            c.reasonReported(ended.lineId, "local");
            compare(endedSpy.count, 1);
            compare(failedSpy.count, 0);
        }

        function test_aCallThatFailedDidNotEndTheOrdinaryWay() {
            var c = classifier(); var ended = call();
            c.callEnded(ended, false);
            c.reasonReported(ended.lineId, "network");
            compare(failedSpy.count, 1);
            compare(endedSpy.count, 0);
        }

        // --- the banner --------------------------------------------------

        function test_theBannerNamesTheContact() {
            var contacts = createTemporaryObject(contactsComponent, root);
            tryVerify(function() { return contacts.count > 0; }, 5000, "no test contacts");
            var manager = createTemporaryObject(managerComponent, root, { contacts: contacts });
            manager.notifyCallEnded({ lineId: "+420505521234", isMultiparty: false });
            compare(manager.posted, [ "Call with Mary Spetzler ended" ]);
        }

        /// No contact: the number as the call screen shows it (legacy's
        /// addressFormatted).
        function test_theBannerShowsTheNumberWithoutAContact() {
            var manager = createTemporaryObject(managerComponent, root);
            manager.notifyCallEnded({ lineId: "5551234567", isMultiparty: false });
            compare(manager.posted, [ "Call with "
                                      + PhoneNumberUtils.formatForDisplay("5551234567", "US", false)
                                      + " ended" ]);
        }

        /// No contact, and the call has a name of its own (a meeting's
        /// title): that, not the line id, which for a meeting is a thread id.
        function test_theBannerShowsTheCallsOwnName() {
            var manager = createTemporaryObject(managerComponent, root);
            manager.notifyCallEnded({ lineId: "19:meeting_AbCdEf@thread.v2", displayName: "Weekly sync",
                                      isMultiparty: false });
            compare(manager.posted, [ "Call with Weekly sync ended" ]);
        }

        /// A contact's name comes before the name the call carries.
        function test_theContactComesBeforeTheCallsOwnName() {
            var contacts = createTemporaryObject(contactsComponent, root);
            tryVerify(function() { return contacts.count > 0; }, 5000, "no test contacts");
            var manager = createTemporaryObject(managerComponent, root, { contacts: contacts });
            manager.notifyCallEnded({ lineId: "+420505521234", displayName: "someone", isMultiparty: false });
            compare(manager.posted, [ "Call with Mary Spetzler ended" ]);
        }

        /// A call over a messaging service carries that service's icon; one
        /// whose service has none, or is not known, the Phone app's.
        function test_theBannerCarriesTheServicesIcon() {
            var services = { transportFor: function(id) {
                return id === "type_teams" ? { icon: "/small.png", bannerIcon: "/teams.png" }
                     : id === "type_plain" ? { icon: "", bannerIcon: "" } : null; } };
            var manager = createTemporaryObject(managerComponent, root, { callTransports: services });
            manager.notifyCallEnded({ lineId: "a", displayName: "Weekly sync", providerId: "type_teams" });
            manager.notifyCallEnded({ lineId: "b", providerId: "type_plain" });
            manager.notifyCallEnded({ lineId: "c", providerId: "type_unknown" });
            manager.notifyCallEnded({ lineId: "d" });
            compare(manager.icons, [ "/teams.png", "", "", "" ]);
        }

        function test_theBannerWithoutANumber() {
            var manager = createTemporaryObject(managerComponent, root);
            manager.notifyCallEnded({ lineId: "", isMultiparty: false });
            compare(manager.posted, [ "Call ended" ]);
        }

        /// A conference's calls end one after the other: one banner for it.
        function test_aConferenceEndsOnce() {
            var manager = createTemporaryObject(managerComponent, root);
            manager.notifyCallEnded({ lineId: "5550001", isMultiparty: true });
            manager.notifyCallEnded({ lineId: "5550002", isMultiparty: true });
            compare(manager.posted, [ "Conference call ended" ]);
        }

        // --- the way back to a call ---------------------------------------

        readonly property var meeting: ({ lineId: "19:meeting_AbCdEf@thread.v2",
                                          displayName: "Weekly sync", providerId: "type_teams" })

        /// Away from a call that goes on: an entry under the service's icon
        /// that leads back; gone when the call screen is back in front.
        function test_awayFromACallThereIsAWayBack() {
            var manager = createTemporaryObject(returnComponent, root, { awayCall: meeting });
            manager.callAway = true;
            compare(manager.entries.length, 0, "posted before the screen had been away a while");
            tryCompare(manager, "entries", [ { message: "Tap to return to call", title: "Weekly sync",
                                               icon: "/teams.png", action: "activecall" } ]);
            manager.giveId("toast-1");
            manager.callAway = false;
            compare(manager.closed, [ "toast-1" ]);
            // and again the next time, as a new entry
            manager.callAway = true;
            tryVerify(function() { return manager.entries.length === 2; });
            manager.giveId("toast-2");
            manager.callAway = false;
            compare(manager.closed, [ "toast-1", "toast-2" ]);
        }

        /// The call screen changing pages is away for a moment: no entry.
        function test_aMomentAwayIsNotAway() {
            var manager = createTemporaryObject(returnComponent, root, { awayCall: meeting });
            manager.callAway = true;
            manager.callAway = false;
            wait(120);
            compare(manager.entries.length, 0);
            compare(manager.closed.length, 0);
        }

        /// The call ends before the notification service has answered: the
        /// entry is taken down when its id comes.
        function test_theEntryOfACallThatEndedMeanwhileGoes() {
            var manager = createTemporaryObject(returnComponent, root, { awayCall: meeting });
            manager.callAway = true;
            tryVerify(function() { return manager.entries.length === 1; });
            manager.callAway = false;
            compare(manager.closed.length, 0, "closed an entry that has no id yet");
            manager.giveId("toast-9");
            compare(manager.closed, [ "toast-9" ]);
        }

        /// One entry however often the call's details change while away, and
        /// none the notification service refused is closed.
        function test_oneEntryPerTimeAway() {
            var manager = createTemporaryObject(returnComponent, root, { awayCall: meeting });
            manager.callAway = true;
            tryVerify(function() { return manager.entries.length === 1; });
            manager.awayCall = { lineId: "x", displayName: "Other", providerId: "type_teams" };
            manager._postReturnToCall();
            manager.giveId("");
            manager._postReturnToCall();
            tryVerify(function() { return manager.entries.length === 2; }, 500,
                      "a refused entry was not asked for again");
            manager.giveId("toast-3");
            manager._postReturnToCall();
            compare(manager.entries.length, 2, "a second entry for the same time away");
            manager.callAway = false;
            compare(manager.closed, [ "toast-3" ]);
        }

        /// A call with neither contact, name nor number.
        function test_aNamelessCallIsInProgress() {
            var manager = createTemporaryObject(returnComponent, root, { awayCall: { lineId: "" } });
            manager.callAway = true;
            tryCompare(manager, "entries", [ { message: "Tap to return to call", title: "Call in progress",
                                               icon: "", action: "activecall" } ]);
        }

        // --- the call screen ---------------------------------------------

        property var network: null
        property var wrapper: null
        property var phone: null

        function init() {
            network = createTemporaryObject(networkComponent, root);
            wrapper = createTemporaryObject(wrapperComponent, root, { manager: network });
            phone = createTemporaryObject(windowComponent, root,
                                          { voiceCallMgrWrapper: wrapper, phoneUiAppTheme: theme });
            verify(phone !== null, "the phone window did not load");
            wrapperEndedSpy.clear();
            wrapperEndedSpy.target = wrapper;
        }

        function findByName(item, name) {
            if (!item)
                return null;
            if (item.objectName === name)
                return item;
            var kids = item.data || [];
            for (var i = 0; i < kids.length; ++i) {
                var found = findByName(kids[i], name);
                if (found)
                    return found;
            }
            return null;
        }

        /// A call answered with the call screen up and in front.
        function talking(lineId) {
            phone.visible = true;
            phone.requestActivate();
            tryVerify(function() { return phone.active; }, 2000, "the phone window is not in front");
            var talkingCall = network.ring(lineId);
            wrapper.answer();
            tryVerify(function() { return phone.callScreenInFront; }, 2000, "no call screen");
            return talkingCall;
        }

        function callState() {
            var label = findByName(phone, "callState");
            verify(label !== null, "no call state on the call screen");
            return label;
        }

        function test_theCallScreenSaysEndedForASecond() {
            var ended = talking("0600000001");
            network.end(ended);
            compare(callState().text, "Ended");
            verify(phone.callScreenInFront, "the call screen went at once");
            wait(500);
            verify(phone.callScreenInFront, "the call screen went before its second");
            tryVerify(function() { return !phone.callScreenInFront; }, 2000,
                      "the call screen stayed up");
        }

        function test_theEndedCallScreenTakesNoTaps() {
            var ended = talking("0600000002");
            var guard = findByName(phone, "endedGuard");
            verify(guard !== null, "no guard");
            verify(!guard.enabled, "taps blocked during the call");
            network.end(ended);
            verify(guard.enabled, "taps not blocked once ended");
        }

        /// A call coming in during that second is not held up by it.
        function test_aNewCallEndsTheSecondAtOnce() {
            var ended = talking("0600000003");
            network.end(ended);
            var hold = findByName(phone, "endedCallScreen");
            verify(hold !== null && hold.running, "the screen is not saying Ended");
            network.ring("0600000004");
            verify(!hold.running, "the ended call's screen waited out its second");
        }

        function test_anEndSeenOnTheCallScreenGetsNoBanner() {
            var ended = talking("0600000005");
            network.end(ended);
            verify(phone.callEndWasSeen("0600000005"));
        }

        /// The user is in another app: the call ended unseen, banner due.
        function test_anEndElsewhereGetsTheBanner() {
            var ended = talking("0600000006");
            var other = createTemporaryObject(otherComponent, root);
            other.requestActivate();
            tryVerify(function() { return !phone.active; }, 2000, "the phone card is still in front");
            network.end(ended);
            verify(!phone.callEndWasSeen("0600000006"));
            // Asked once; asked again it answers for now.
            verify(!phone.callEndWasSeen("0600000006"));
        }

        // What main.qml asks when the wrapper says a call ended.
        function bannerDueAtEachEnd() {
            var due = [];
            wrapper.callEnded.connect(function(call) {
                due.push(!phone.callEndWasSeen(call.lineId));
            });
            return due;
        }

        /// The reason first and the end after, as imsd sends them: the banner
        /// is decided before the window notes the end.
        function endWithTheReasonFirst(call) {
            wrapper._callEnds.reasonReported(call.lineId, "remote");
            network.end(call);
        }

        /// A call that rang out in the card left its note behind (no banner
        /// is asked for a missed call); a call to the same number half a
        /// minute later, ended on the call screen, got the banner (hammerhead,
        /// 5 Dec 2026).
        function test_aMissedCallsNoteDoesNotDecideTheNextCall() {
            phone.visible = true;
            phone.requestActivate();
            tryVerify(function() { return phone.active; }, 2000);
            var missed = network.ring("0600000008");
            network.end(missed);
            var due = bannerDueAtEachEnd();
            var ended = talking("0600000008");
            endWithTheReasonFirst(ended);
            compare(due, [ false ], "a banner over the call screen");
        }

        /// Decided before the end was noted, the note must not outlive it: the
        /// next call to the number, ended out of sight, does get its banner.
        function test_aDecidedEndLeavesNothingForTheNextCall() {
            var due = bannerDueAtEachEnd();
            var first = talking("0600000009");
            endWithTheReasonFirst(first);
            var second = talking("0600000009");
            var other = createTemporaryObject(otherComponent, root);
            other.requestActivate();
            tryVerify(function() { return !phone.active; }, 2000);
            endWithTheReasonFirst(second);
            compare(due, [ false, true ]);
        }

        /// What the banner hangs on: the wrapper says the call ended.
        function test_theWrapperSaysTheCallEnded() {
            var ended = talking("0600000007");
            network.end(ended);
            wrapperEndedSpy.wait(3000);
            compare(wrapperEndedSpy.signalArguments[0][0].lineId, "0600000007");
        }
    }
}
