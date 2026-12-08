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

/*
 * The other party putting the call on hold. oFono keeps the call active and
 * sets RemoteHeld; the card and the call line say so instead of counting on.
 */
Item {
    id: root
    width: 480
    height: 800

    TestCase {
        name: "RemoteHold"
        when: windowShown

        PhoneUiTheme { id: theme }

        Component {
            id: callComponent
            QtObject {
                property string handlerId: ""
                property string providerId: ""
                property string lineId: "5550101"
                property int status: VoiceCall.STATUS_ACTIVE
                property string statusText: "active"
                property bool isIncoming: false
                property bool isMultiparty: false
                property bool isRemoteHeld: false
                property int duration: 65
                function hangup() {}
            }
        }
        Component {
            id: wrapperComponent
            VoiceCallMgrWrapper {}
        }
        Component {
            id: lineComponent
            CallLineDelegate { width: 480 }
        }
        Component {
            id: pageComponent
            ActiveCallPage { width: 480; height: 800 }
        }

        function makeCall(id) {
            var call = createTemporaryObject(callComponent, root, { handlerId: id });
            verify(call !== null, "the call did not load");
            return call;
        }

        function makePage(call) {
            var wrapper = createTemporaryObject(wrapperComponent, root);
            verify(wrapper !== null, "the wrapper did not load");
            wrapper.synergyTransports = { "test": { calls: [call] } };
            wrapper.callsRevision = wrapper.callsRevision + 1;
            var page = createTemporaryObject(pageComponent, root,
                                             { appTheme: theme, voiceCallMgrWrapper: wrapper,
                                               voiceCall: call });
            verify(page !== null, "the call page did not load");
            return page;
        }

        function test_theCardSaysTheOtherPartyHeldTheCall() {
            var call = makeCall("r1");
            var page = makePage(call);
            compare(findChild(page, "callState").text, "01:05");

            call.isRemoteHeld = true;
            compare(findChild(page, "callState").text, "Held by other party");

            call.isRemoteHeld = false;
            compare(findChild(page, "callState").text, "01:05");
        }

        function test_aCallWeHoldIsStillOnHold() {
            var call = makeCall("r2");
            var page = makePage(call);
            call.status = VoiceCall.STATUS_HELD;
            call.isRemoteHeld = true;
            compare(findChild(page, "callState").text, "On hold");
        }

        function test_theCallLineSaysTheOtherPartyHeldTheCall() {
            var call = makeCall("r3");
            var line = createTemporaryObject(lineComponent, root,
                                             { voiceCall: call, appTheme: theme, lineDuration: 65 });
            verify(line !== null, "the call line did not load");
            compare(line.stateText, "01:05");
            call.isRemoteHeld = true;
            compare(line.stateText, "Held by other party");
        }
    }
}
