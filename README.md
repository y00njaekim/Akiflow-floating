# Akiflow Floating

Keep today's Akiflow tasks in view while you work in other Mac apps. The floating panel follows you across desktops and full-screen apps. It shows tasks planned for the current day, including the ones you've finished.

![Placeholder for a screenshot of the floating task panel](docs/images/preview-placeholder.svg)

## Build and open the app

The app runs on macOS 13 or later. To build it, install recent Xcode Command Line Tools with the Swift compiler and macOS SDK. To connect your account, you'll need an Akiflow plan or trial that includes MCP access. [Akiflow MCP guide](https://product.akiflow.com/en/help/articles/4302815-akiflow-mcp)

```sh
git clone https://github.com/y00njaekim/Akiflow-floating.git
cd Akiflow-floating
./build.sh
open "build/Akiflow Floating.app"
```

Select **Connect to Akiflow** in the panel and authorize the app in your browser. The app connects directly to Akiflow and stores its OAuth credentials in the macOS Keychain.

## Use the floating panel

- **See your schedule.** Timed tasks show their start time and duration on the right, with date-only tasks below them. The panel uses the Mac's local date and refreshes every minute, when the Mac wakes, and when the day changes.
- **Reorder tasks.** Drag a block onto another block in the same section. The app remembers the order locally for that day.
- **Track work in progress.** Right-click a task and choose **Add to Focus**, or drag it into Focus. Keep several tasks there while switching between them. Choose **Remove from Focus** to return a task to the regular list. Focus is local to this Mac and lasts for the planned day.
- **Mark a task as waiting.** Right-click a task and select **I/O bound** or **Waiting for AI**. The selected tags appear under its title and sync to Akiflow. Select a checked tag again to remove it when the wait ends.
- **Leave a handoff note for yourself.** Click a task title to open its Akiflow description, jot down where you stopped, and choose **Save** (⌘S). If the note changed in Akiflow while you were typing, you can review both versions before saving.
- **Mark a task complete.** Click the circle next to its title. The app marks it complete in Akiflow and moves it to the collapsible **Completed** section with its title struck through.
- **Hide private tasks.** Tasks are visible by default. Open **Manage Visibility…** from the checklist icon in the menu bar and turn off individual tasks. Visibility applies to the planned date. A task scheduled for a new date is visible again.
- **Hide or reopen the panel.** Hover over the panel to reveal its close button. Choose **Show Task List** from the menu bar to bring it back.

## License

Released under the [MIT License](LICENSE).
