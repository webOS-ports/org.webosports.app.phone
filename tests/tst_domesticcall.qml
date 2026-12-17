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

/**
 * Which calls are international, and so which preferred service they go over.
 * A number of the home country is domestic also when it is written with its
 * country code, as call logs and contacts usually have it.
 */
TestCase {
    id: testCase
    name: "DomesticCall"

    CallTransports { id: transports }

    // What the platform's phonenumberlib makes of these numbers; the desktop
    // stand-in knows no regions.
    readonly property var normalized: ({
        "+31612345678|NL": "-8765432-16-13-+",
        "0031612345678|NL": "-8765432-16-13-+",
        "612345678|NL": "-8765432-16-13-+",
        "+4915112345678|NL": "-876543211-51-94-+",
        "15112345678|NL": "-87654321151---",
        "+31612345678|DE": "-8765432-16-13-+",
        "612345678|DE": "-876543-216-94-+"
    })

    DialProxy {
        id: proxy
        callTransports: transports
        countryCode: "NL"
        normalizer: (number, region) => testCase.normalized[number + "|" + region]
                                        || "-" + number.split("").reverse().join("") + "---"
    }

    SignalSpy { id: asked; target: proxy; signalName: "transportChoiceRequired" }

    function init() {
        transports.transports = { "com.palm.telephony": { templateId: "com.palm.telephony" },
                                  "com.palm.signal": { templateId: "com.palm.signal" } };
        proxy.countryCode = "NL";
        proxy.preferredDomesticService = "com.palm.telephony";
        proxy.preferredInternationalService = "com.palm.signal";
        asked.clear();
    }

    function test_service_data() {
        return [
            { tag: "national", number: "0612345678", region: "NL", service: "com.palm.telephony" },
            { tag: "home country code", number: "+31612345678", region: "NL", service: "com.palm.telephony" },
            { tag: "written with spaces", number: "+31 6 1234-5678", region: "NL", service: "com.palm.telephony" },
            { tag: "00 and home country code", number: "0031612345678", region: "NL", service: "com.palm.telephony" },
            { tag: "another country", number: "+4915112345678", region: "NL", service: "com.palm.signal" },
            { tag: "the same number from abroad", number: "+31612345678", region: "DE", service: "com.palm.signal" },
            { tag: "cannot be parsed", number: "+999123", region: "NL", service: "com.palm.signal" },
            { tag: "home region unknown", number: "+31612345678", region: "", service: "com.palm.signal" }
        ];
    }

    function test_service(data) {
        proxy.countryCode = data.region;
        compare(proxy.chooseTransport(data.number), data.service);
    }

    // The answer is remembered for the kind of call that was asked about.
    function test_asksAboutADomesticCall() {
        proxy.preferredDomesticService = "none";
        compare(proxy.chooseTransport("+31612345678"), "");
        compare(asked.count, 1);
        compare(asked.signalArguments[0][0].isInternational, false);
    }
}
