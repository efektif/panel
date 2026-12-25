import QtQuick

// What the panel's keyboard handling asks of a page. Each returns true when it
// used the key.
Item {
    property var panel: null
    property string hint: ""
    property Item startsIn: null // the field that opens with the keyboard, if any
    function step(dy) { return false }
    function activate() { return false }
    function remove() { return false }
    function key(text) { return false }
    function back() { return false }
}
