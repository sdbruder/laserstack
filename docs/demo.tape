# Render the front page recording with VHS:
#   vhs docs/demo.tape
# Run from the repository root, with `laser` in PATH, a clean stack and no
# existing helloworld project. The tape creates the project, brings the stack
# up, checks HTTPS and lists the containers; it does not open a browser.
Output "docs/demo.gif"

Require laser
Require curl

Set Shell "bash"
Set Width 1000
Set Height 602
Set FontSize 16
Set Padding 24
Set TypingSpeed 25ms
Set Theme "GitHub Dark"

Env LASER_UP_NO_DASHBOARD "1"

Hide
Type "open() { :; }; export -f open"
Enter
Type "PS1='$ '"
Enter
Type "clear"
Enter
Show

Type "laser new helloworld"
Enter
Sleep 500ms
Type "laser up"
Enter
Sleep 4s
Type "curl -sSI https://helloworld.localdev.it/ | head -n 3"
Enter
Sleep 1s
Type "laser ps --format 'table {{.Name}}\t{{.Image}}\t{{.Status}}'"
Enter
Sleep 4s
