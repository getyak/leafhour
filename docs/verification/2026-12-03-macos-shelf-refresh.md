# macOS shelf refresh verification

My Library requests a fresh account snapshot when it becomes visible in the active app. An open book keeps its existing reading session. Foreground and manual refreshes that overlap share one request. Changing account scope cancels the old request and prevents its result from reaching the new scope.

The controlled desktop test held a refresh response while a second caller entered. The original implementation sent two shelf requests for the overlapping refreshes. The changed model sent one and kept the shelf available. All ten macOS tests passed using isolated fixtures.
