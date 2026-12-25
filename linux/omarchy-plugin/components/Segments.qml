import QtQuick
import qs.Ui
import "."

// One of a few. Tab reaches the group, the arrows move inside it.
ButtonGroup {
    foreground: Theme.fg
    fontSize: Theme.font.bodySmall
    Accessible.role: Accessible.PageTabList
}
