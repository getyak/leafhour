# iPhone reader orders mixed notes by modification time

The in-reader notes list puts the most recently modified records first. The order works when a newer device note and older account history arrive through different paths.

The isolated iPhone simulator reproduced the older Web note above a newer device note before the fix. The same test passed after sorting by modification time. Both notes stayed in view and the newer local record kept its accessible sync status.
