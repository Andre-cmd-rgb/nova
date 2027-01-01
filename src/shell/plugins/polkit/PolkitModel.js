.pragma library

// What a request is for, on one line. pkexec gives the command it runs and
// says little else; the App Center's has the packages, which anybody may ask
// for; any other message is its service's own: "Authentication is required to
// set the time zone" goes on from the card's title, "To set the time zone."
// The command is in quotes, as its own words could go on as the card's do, but
// for the one of Nova's that turns printing on, which is always the same.
function purpose(message) {
  const said = String(message || "").replace(/\s+/g, " ").trim()
  const app = /^Authentication is required to run "\/usr\/lib\/nova\/nova-apps-apply ([\w@.+ -]+)"$/.exec(said)
  if (app) {
    const [action, name, ...extras] = app[1].split(" ")
    const verb = { install: "Install ", remove: "Remove " }[action]
    if (verb && name)
      return verb + name + (extras.length ? ", with " + extras.join(", ").replace(/, (?=[^,]*$)/, " and ") : "")
        + (action === "install" && name === "cups" ? ", and turn printing on." : ".")
    if (action === "setup")
      return "Set up the App Center, with Flatpak and the list of apps."
  }
  const other = /^Authentication is (?:needed|required) to (?!run [`'"])(.+?)\.?$/i.exec(said)
  if (other) return "To " + other[1] + "."
  if (said === "Privileges are required to enroll or delete fingerprints.") return "To add or remove a fingerprint."
  if (said === "Authentication is needed to run `/usr/bin/systemctl enable --now cups.socket' as the super user")
    return "Turn printing on."
  return said.replace(/^Authentication is (?:needed|required) to run [`']([^`'“”]+)[`'] as the super user\.?$/i,
    "“$1” wants to run as root, with full control of this computer.")
}

// The account whose password is meant: the one polkit chose, "" for none, or
// for a group, which names no one.
function account(identity) {
  return identity && !identity.isGroup ? String(identity.displayName || identity.string || "").trim() : ""
}

// The question for the card (PromptsModel.question()) of a polkit <flow>. The
// field is for the password until PAM asks for something else.
function question(flow) {
  const asked = flow.isResponseRequired ? String(flow.inputPrompt || "").replace(/[\s:]+$/, "") : ""
  const whose = account(flow.selectedIdentity)
  return {
    title: "Password needed",
    text: purpose(flow.message),
    fields: [{
      id: "answer",
      label: asked !== "" && !/^password$/i.test(asked) ? asked : whose ? "Password for " + whose : "Password",
      secret: !(flow.isResponseRequired && flow.responseVisible)
    }],
    accept: "Allow"
  }
}
