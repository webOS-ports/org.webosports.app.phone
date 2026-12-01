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
import "../qml/services"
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
 *
 * What the log says instead is the operator of the SIM the call went over,
 * "Odido", recorded with the call. TelephonyManager runs here against the
 * QOfono stand-ins, whose one modem is /mock/modem0.
 */
Item {
    id: root

    ContactsModel {
        id: noContacts
        countryCode: "NL"
        function personByPhoneNumber(n) { return null; }
    }

    TelephonyManager { id: telephony }

    // CallHistory with db8 replaced by a list of what it would have written.
    CallHistory {
        id: history
        personListModel: noContacts
        telephonyManager: telephony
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

        function test_ofonoModemPath() {
            compare(ServiceLabels.ofonoModemPath("ofono-/ril_0"), "/ril_0");
            compare(ServiceLabels.ofonoModemPath("com.palm.telegram"), "");
            compare(ServiceLabels.ofonoModemPath(""), "");
        }

        function test_cellularOperatorName() {
            var op = ServiceLabels.cellularOperatorName;
            var two = { "/ril_0": { sim: "Odido", network: "Vodafone DE" },
                        "/ril_1": { sim: "", network: "KPN" } };
            compare(op("ofono-/ril_0", "/ril_0", two), "Odido", "the SIM's operator, also when roaming");
            compare(op("ofono-/ril_1", "/ril_0", two), "KPN",
                    "the second SIM's own, its network's name as it carries none");
            compare(op("ofono-/ril_2", "/ril_0", two), "", "a modem with no names known");
            compare(op("", "/ril_0", two), "Odido", "a call with no provider goes by the default modem");
            compare(op("com.palm.telegram", "/ril_0", two), "", "not for a Synergy call");
            compare(op("ofono-/ril_0", "/ril_0", { "/ril_0": { sim: "", network: "" } }), "", "nothing known");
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

        function test_cellular_call_records_the_operator() {
            telephony.simManagerObject.serviceProviderName = "Odido";
            var w = logged("ofono-/mock/modem0");
            compare(w.group.recentcall_address.operatorName, "Odido", "the row's address");
            compare(w.call.from.operatorName, "Odido", "the phone's own end");
            compare(w.call.to[0].operatorName, "Odido");
        }

        // A second SIM is logged with its own operator, not the first one's.
        // The stand-in's second SIM reports "LuneOS Mock".
        function test_second_sim_records_its_own_operator() {
            telephony.simManagerObject.serviceProviderName = "Odido";
            telephony.modemManagerObject.modems = [ "/mock/modem0", "/mock/modem1" ];
            try {
                compare(logged("ofono-/mock/modem1").group.recentcall_address.operatorName,
                        "LuneOS Mock", "the second SIM's");
                compare(logged("ofono-/mock/modem0").group.recentcall_address.operatorName,
                        "Odido", "the first SIM's");
            } finally {
                telephony.modemManagerObject.modems = [ "/mock/modem0" ];
            }
        }

        // A modem oFono does not list gets no name at all.
        function test_unknown_modem_records_no_operator() {
            telephony.simManagerObject.serviceProviderName = "Odido";
            var w = logged("ofono-/ril_1");
            compare(w.group.recentcall_address.service, "com.palm.telephony");
            verify(w.group.recentcall_address.operatorName === undefined,
                   "no name: " + w.group.recentcall_address.operatorName);
        }

        function test_synergy_call_keeps_its_account() {
            var w = logged("com.palm.telegram");
            verify(w.group.recentcall_address.operatorName === undefined, "no operator");
            compare(w.group.recentcall_address.service, "com.palm.telegram");
            verify(w.group.groupId.indexOf("com.palm.telegram") >= 0,
                   "a Synergy call is a group of its own: " + w.group.groupId);
        }
    }
}
