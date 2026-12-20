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

import "../qml/services"

/*
 * Calls go out on oFono's default voice modem.
 *
 * On a Pixel 6a with an eSIM alone in the second slot, oFono's default
 * voice modem was /ril_1, but the app dialled on the nemo manager's first
 * provider, /ril_0: the empty slot. Every call failed at once with
 * INTERNAL_ERR (RCM_E_SUBSCRIPTION_NOT_AVAILABLE in the radio log).
 */
Item {
    id: root

    /// Behaves as voicecall's declarative VoiceCallManager does here:
    /// defaultProviderId is the provider whose id ends in modemPath, the
    /// first while modemPath is empty, and none when no provider matches.
    Component {
        id: managerComponent
        QtObject {
            property var providerIds: [ "ofono-/mock/modem0", "ofono-/mock/modem1" ]
            property string modemPath: ""
            property string dialledOn: ""
            property string dialledNumber: ""
            property var activeVoiceCall: null
            property var voiceCalls: null
            readonly property string defaultProviderId: {
                if (modemPath === "")
                    return providerIds.length ? providerIds[0] : "";
                for (var i = 0; i < providerIds.length; ++i)
                    if (providerIds[i].endsWith(modemPath))
                        return providerIds[i];
                return "";
            }
            signal error(string message)
            function dial(provider, number) { dialledOn = provider; dialledNumber = number; }
        }
    }

    Component { id: telephonyComponent; TelephonyManager {} }
    Component { id: wrapperComponent; VoiceCallMgrWrapper {} }

    TestCase {
        name: "VoiceModem"

        function test_firstModemWithoutModemManager() {
            var telephony = createTemporaryObject(telephonyComponent, root);
            verify(telephony);
            compare(telephony.voiceModemPath, "/mock/modem0");
            compare(telephony.getModemPath(), "/mock/modem0");
        }

        function test_defaultVoiceModem() {
            var telephony = createTemporaryObject(telephonyComponent, root);
            telephony.modemManagerObject.modems = [ "/mock/modem0", "/mock/modem1" ];
            telephony.slotManagerObject.defaultVoiceModem = "/mock/modem1";
            telephony.slotManagerObject.valid = true;
            compare(telephony.voiceModemPath, "/mock/modem1");
            compare(telephony.getModemPath(), "/mock/modem1");
        }

        function test_firstModemUntilOneIsChosen() {
            var telephony = createTemporaryObject(telephonyComponent, root);
            telephony.slotManagerObject.valid = true;
            compare(telephony.voiceModemPath, "/mock/modem0");
        }

        function test_dialOnVoiceModem() {
            var manager = createTemporaryObject(managerComponent, root);
            var wrapper = createTemporaryObject(wrapperComponent, root, { manager: manager, modemPath: "/mock/modem1" });
            verify(wrapper);
            wrapper.dial("0612345678");
            compare(manager.dialledOn, "ofono-/mock/modem1");
            compare(manager.dialledNumber, "0612345678");
        }

        function test_dialWithoutModemPath() {
            var manager = createTemporaryObject(managerComponent, root);
            var wrapper = createTemporaryObject(wrapperComponent, root, { manager: manager });
            wrapper.dial("0612345678");
            compare(manager.dialledOn, "ofono-/mock/modem0");
        }

        function test_noProviderForModem() {
            var manager = createTemporaryObject(managerComponent, root);
            var wrapper = createTemporaryObject(wrapperComponent, root, { manager: manager, modemPath: "/mock/modem7" });
            ignoreWarning(new RegExp("No call provider for modem /mock/modem7"));
            wrapper.dial("0612345678");
            compare(manager.dialledOn, "");
        }
    }
}
