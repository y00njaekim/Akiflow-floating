# Akiflow Floating

A floating macOS panel for the tasks you've planned in Akiflow today. Keep the tasks you're working on in **Focus**, mark I/O-bound tasks, and leave yourself a note before switching context. The panel stays in view across desktops and full-screen apps.

<img src="docs/images/today.png" width="350" alt="Today panel with two tasks in Focus, one tagged I/O bound, followed by scheduled and completed tasks.">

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
| Focus on a task | Drag it into **Focus**, or right-click and choose **Add to Focus**. You can keep several tasks here. Choose **Remove from Focus** when you switch away. |
| Show only focused tasks | Click **−** in the Today header to shrink the panel to Focus. Click **+** to restore the full list and its previous height. |
| Mark an I/O-bound task | Right-click and choose **I/O bound**. The tag appears under the title. Choose it again to remove it. |
| Leave a note | Click the task title, write where you left off, and press **⌘S** to save to the Akiflow task description. If the note changed in Akiflow while you were writing, you can review both versions before saving. |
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
