# Akiflow Floating

A floating macOS panel for the tasks you've planned in Akiflow today. Keep the full list alongside your work, or shrink the panel to just the tasks in **Focus**. It stays in view across desktops and full-screen apps.

| Today | Focus only |
| --- | --- |
| <img src="docs/images/today.png" width="350" alt="Full panel showing Focus, Tasks, and Completed, with a minus button in the header."> | <img src="docs/images/focus-only.png" width="350" alt="The same panel collapsed to two Focus tasks, with a plus button to restore the full list."> |

Drag a task into **Focus** or right-click it and choose **Add to Focus**. Click **⊖** in the Today header to show only those tasks. Click **⊕** to bring back the full list at its previous height. To move a task out of Focus, right-click it and choose **Remove from Focus**.

## Get started

You'll need macOS 13 or later, recent Xcode Command Line Tools to build the app, and an Akiflow account with MCP access. [Akiflow MCP setup guide](https://product.akiflow.com/en/help/articles/4302815-akiflow-mcp)

```sh
git clone https://github.com/y00njaekim/Akiflow-floating.git
cd Akiflow-floating
./build.sh
open "build/Akiflow Floating.app"
```

Click **Connect to Akiflow** and finish signing in through your browser. The app connects directly to Akiflow and stores its credentials in the macOS Keychain.

## Work from the panel

| Action | How |
| --- | --- |
| Mark an I/O-bound task | Right-click and choose **I/O bound**. The tag appears under the title. Choose it again to remove it. |
| Leave a note | Click a task card, write where you left off, and press **⌘S** to save to the Akiflow task description. If the note changed in Akiflow while you were writing, you can review both versions before saving. |
| Reorder tasks | Drag a task onto another task in the same section. Timed tasks initially appear in start-time order, with the time and duration on the right. Date-only tasks follow. |
| Complete a task | Click the circle beside its title. It moves to **Completed**, where you can still see what you finished today. |

<img src="docs/images/task-notes.png" width="340" alt="Task Notes for Review the empty state, with a reminder to check the narrow window when the review comes back.">

### Visibility and sync

Tasks are visible by default. To hide a private task, open the checklist icon in the macOS menu bar and choose **Manage Visibility…**. To hide the whole panel, hover over it and click its close button. Choose **Show Task List** in the menu bar to reopen it.

- **Saved to Akiflow:** task notes, quick tags, and completion.
- **Saved on this Mac for the planned day:** Focus membership, manual order, and visibility. A hidden task becomes visible again if you schedule it for another day.

The panel uses your Mac's local date. It refreshes every minute, when the Mac wakes, and when the day changes. Click the refresh button to fetch changes immediately.

## License

[MIT License](LICENSE)
