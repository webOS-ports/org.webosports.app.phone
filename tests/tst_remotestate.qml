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
import "fakes"

/**
 * The other end making a call part of a conference it hosts: oFono's
 * RemoteMultiparty, as voicecall passes it on (isRemoteMultiparty). Seen on
 * 2026-12-08 with a LuneOS phone in a conference an Android phone made: the
 * network told the LuneOS phone, but its call screen showed a plain call.
 * tst_remotehold covers the other end holding a call.
 *
 * - put in a conference by the other end: "Conference call" by the
 *   network's name, a single call still, with its own number and time;
 * - our own conference is shown as before, held at the far end or not;
 * - with two calls up, each line says it for itself.
 */
Item {
    id: root
    width: 480
    height: 800

    TestCase {
        name: "RemoteState"
        when: windowShown

        PhoneUiTheme { id: theme }

        Component {
            id: networkComponent
            FakeCallNetwork {}
        }
        Component {
            id: wrapperComponent
            VoiceCallMgrWrapper {}
        }
        Component {
            id: pageComponent
            ActiveCallPage { width: 480; height: 800 }
        }

        Component {
            id: lineComponent
            CallLineDelegate { width: 480 }
        }
        Component {
            id: transportsComponent
            CallTransports {}
        }
        Component {
            id: imsCallComponent
            QtObject {
                property string handlerId: "ims"
                property string providerId: "ofono-/ril_0"
                property string lineId: "0600000003"
                property int status: VoiceCall.STATUS_ACTIVE
                property bool isIncoming: false
                property bool isMultiparty: false
                property bool isIms: true
                property bool isRemoteHeld: false
                property bool isRemoteMultiparty: false
                property int duration: 0
            }
        }

        property var network: null
        property var wrapper: null

        function init() {
            network = createTemporaryObject(networkComponent, root);
            verify(network !== null, "the fake network did not load");
            wrapper = createTemporaryObject(wrapperComponent, root, { manager: network });
            verify(wrapper !== null, "the wrapper did not load");
        }

        function page(call) {
            var p = createTemporaryObject(pageComponent, root,
                                          { appTheme: theme, voiceCallMgrWrapper: wrapper,
                                            voiceCall: call });
            verify(p !== null, "the call page did not load");
            return p;
        }

        /// One call, answered and talking.
        function talking() {
            var call = network.ring("0600000001");
            wrapper.answer();
            compare(call.status, VoiceCall.STATUS_ACTIVE);
            call.duration = 65;
            return call;
        }

        /// Every item under item with this objectName.
        function findAll(item, name) {
            var found = [];
            for (var i = 0; i < item.children.length; i++) {
                var child = item.children[i];
                if (child.objectName === name)
                    found.push(child);
                found = found.concat(findAll(child, name));
            }
            return found;
        }

        function test_inTheOtherEndsConference() {
            var call = talking();
            var p = page(call);
            var detail = findChild(p, "callDetail");
            verify(detail !== null, "no detail line");
            verify(!detail.visible, "a detail line for a plain cellular call");

            call.isRemoteMultiparty = true;
            compare(detail.text, "Conference call");
            verify(detail.visible);
            // Still one call, with its own number and time
            verify(!p.conferenceOnly);
            compare(findChild(p, "callState").text, "01:05");

            call.isRemoteMultiparty = false;
            verify(!detail.visible);
        }

        /// The detail line keeps the network after "Conference call"
        function test_conferenceAndNetwork() {
            var call = createTemporaryObject(imsCallComponent, root);
            var transports = createTemporaryObject(transportsComponent, root);
            var line = createTemporaryObject(lineComponent, root,
                                             { voiceCall: call, callTransports: transports,
                                               appTheme: theme });
            verify(line !== null, "the call line did not load");
            compare(line.detailLabel, "VoLTE");
            call.isRemoteMultiparty = true;
            compare(line.detailLabel, "Conference call \u00b7 VoLTE");
            compare(findChild(line, "lineDetail").text, "Conference call \u00b7 VoLTE");
        }

        /// Our own conference is shown as ours, whatever the network says
        function test_ourConferenceAsBefore() {
            var call = talking();
            call.isMultiparty = true;
            call.isRemoteMultiparty = true;
            call.isRemoteHeld = true;
            var p = page(call);
            compare(p.detailLabel, "");
        }

        /// Our own conference times itself, though a party in it holds
        function test_ourConferenceCardKeepsTime() {
            var first = network.ring("0600000001");
            wrapper.answer();
            var second = network.wait("0600000002");
            second.answer();
            first.status = VoiceCall.STATUS_ACTIVE;
            first.isMultiparty = true;
            second.isMultiparty = true;
            first.duration = 90;
            second.duration = 30;
            first.isRemoteHeld = true;
            second.isRemoteHeld = true;

            var p = page(first);
            verify(p.conferenceOnly, "not shown as a conference");
            compare(findChild(p, "callState").text, "01:30");
        }

        /// With two calls up, each line says it for itself
        function test_eachLine() {
            var first = network.ring("0600000001");
            wrapper.answer();
            var second = network.wait("0600000002");
            second.answer();
            compare(first.status, VoiceCall.STATUS_HELD);
            compare(second.status, VoiceCall.STATUS_ACTIVE);
            second.duration = 30;

            var p = page(second);
            verify(p.multipleLines);
            waitForRendering(p);

            function texts(name) {
                return findAll(p, name).filter(function(t) { return t.visible; })
                                       .map(function(t) { return t.text; }).sort();
            }

            compare(texts("lineState"), ["00:30", "On hold"]);
            compare(texts("lineDetail"), []);

            second.isRemoteHeld = true;
            second.isRemoteMultiparty = true;
            compare(texts("lineState"), ["Held by other party", "On hold"]);
            compare(texts("lineDetail"), ["Conference call"]);
        }
    }
}
