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

import "../qml/services/LaunchActionHandler.js" as LaunchActionHandler
import "../qml/services/PhoneNumberUtils.js" as PhoneNumberUtils

/**
 * The launch parameters between Phone and the other apps, and the lists on
 * the records they share.
 */
TestCase {
    name: "ContactLaunch"

    function source(name) {
        var request = new XMLHttpRequest();
        request.open("GET", Qt.resolvedUrl("../qml/views/" + name), false);
        request.send();
        verify(request.responseText.length > 0, name + " is readable");
        return request.responseText;
    }

    // Contacts takes { launchType, id } and { launchType, contact }
    // (its src/util/launch.js) and opens empty on anything else.
    function test_contactsParameters_data() {
        return [
            { tag: "CallGroupDetails.qml", show: true, add: true },
            { tag: "FavouritePage.qml", show: true, add: false },
            { tag: "IncomingCallStrip.qml", show: true, add: false },
            { tag: "IncomingCallView.qml", show: true, add: false },
            { tag: "ActiveCallPage.qml", show: false, add: true }
        ];
    }

    function test_contactsParameters(data) {
        var text = source(data.tag);
        compare(/launchType: "showPerson", id: /.test(text), data.show);
        compare(/launchType: "newContact", contact: \{ phoneNumbers: /.test(text), data.add);
        verify(!/\{ personId: |\{ newContact: /.test(text), "the parameters Contacts does not know");
    }

    function test_telNumber() {
        var tel = LaunchActionHandler.telNumber;
        compare(tel("tel:%2B31205550101"), "+31205550101", "as Contacts sends it");
        compare(tel("tel:+31-20-555-0101"), "+31205550101");
        compare(tel("TEL://0205550101"), "0205550101");
        compare(tel("tel:0205550101;ext=12"), "0205550101");
        compare(tel("tel:%zz"), "");
        compare(tel("http://www.example.org"), "");
        compare(tel(undefined), "");
    }

    ListModel { id: rows }

    // On the device a record's list has [] and length, but is no Array and
    // has no get().
    function test_asArray() {
        var asArray = PhoneNumberUtils.asArray;
        compare(asArray({ length: 2, 0: "a", 1: "b" }), ["a", "b"], "a record's list");
        compare(asArray(["a"]), ["a"]);
        compare(asArray(undefined), []);
        rows.append({ value: "a" });
        compare(asArray(rows)[0].value, "a", "a model");
    }

    function test_primaryNumberOfARecord() {
        var list = { length: 2, 0: { value: "1" }, 1: { value: "2", primary: true } };
        compare(PhoneNumberUtils.primaryPhoneNumber({ phoneNumbers: list }), "2");
    }
}
