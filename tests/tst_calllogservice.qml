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

import "../qml/model"
import "../qml/services/ServiceLabels.js" as ServiceLabels

/*
 * A cellular call goes into the log as com.palm.telephony, whatever
 * voicecall-manager calls its provider.
 *
 * Its oFono provider is "ofono-/ril_0", and that went into the log as the
 * call's service, so on the Galaxy A3 every cellular call came back as a
 * call over some other account: "OFONO-/RIL_0" under the number, and a
 * call back through a transport that does not exist. The row's side of it
 * (entries already logged that way) is in tst_calllogrow.
 */
Item {
    id: root

    ContactsModel {
        id: noContacts
        countryCode: "NL"
        function personByPhoneNumber(n) { return null; }
    }

    // CallHistory with db8 replaced by a list of what it would have written.
    CallHistory {
        id: history
        personListModel: noContacts
        property var written: []
        function __queryDB(action, params, handleResultFct) {
            if (action === "put" || action === "merge")
                written = written.concat(params.objects);
            else if (action === "find")
                handleResultFct({ payload: JSON.stringify({ returnValue: true, results: [] }) });
        }
    }

    TestCase {
        name: "CallLogService"

        function test_callLogService() {
            compare(ServiceLabels.callLogService("ofono-/ril_0"), ServiceLabels.TIL, "oFono's provider");
            compare(ServiceLabels.callLogService("ofono-/ril_1"), ServiceLabels.TIL, "the second SIM");
            compare(ServiceLabels.callLogService(""), ServiceLabels.TIL, "no provider");
            compare(ServiceLabels.callLogService(undefined), ServiceLabels.TIL, "no provider at all");
            compare(ServiceLabels.callLogService("com.palm.telephony"), ServiceLabels.TIL);
            compare(ServiceLabels.callLogService("com.palm.telegram"), "com.palm.telegram",
                    "a Synergy account is kept");
        }

        function logged(provider) {
            history.written = [];
            history.addEndedCall({ lineId: "+31612345678", providerId: provider, duration: 61000,
                                   isIncoming: false, handlerId: "h1" });
            var group = null, call = null;
            for (var i = 0; i < history.written.length; ++i) {
                var o = history.written[i];
                if (o._kind === "com.palm.phonecallgroup:1") group = o;
                if (o._kind === "com.palm.phonecall:1") call = o;
            }
            verify(group !== null && call !== null, "a call and its group are written");
            return { group: group, call: call };
        }

        function test_ofono_call_is_logged_as_cellular() {
            var w = logged("ofono-/ril_0");
            compare(w.group.recentcall_address.service, "com.palm.telephony");
            compare(w.call.to[0].service, "com.palm.telephony");
            compare(w.call.from.service, "com.palm.telephony");
            verify(w.group.groupId.indexOf("ofono") < 0,
                   "the group id is the legacy cellular one: " + w.group.groupId);
        }

        function test_synergy_call_keeps_its_account() {
            var w = logged("com.palm.telegram");
            compare(w.group.recentcall_address.service, "com.palm.telegram");
            verify(w.group.groupId.indexOf("com.palm.telegram") >= 0,
                   "a Synergy call is a group of its own: " + w.group.groupId);
        }
    }
}
