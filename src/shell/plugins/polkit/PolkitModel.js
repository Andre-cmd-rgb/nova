.pragma library

// What a request is for, on one line. pkexec gives the command it runs and
// says little else; any other message is its service's own. The command is
// in quotes, as its own words could go on as the card's do.
function purpose(message) {
  return String(message || "").replace(/\s+/g, " ").trim()
    .replace(/^Authentication is (?:needed|required) to run [`']([^`'“”]+)[`'] as the super user\.?$/i,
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
    title: "Authentication needed",
    text: purpose(flow.message),
    fields: [{
      id: "answer",
      label: asked !== "" && !/^password$/i.test(asked) ? asked : whose ? "Password for " + whose : "Password",
      secret: !(flow.isResponseRequired && flow.responseVisible)
    }],
    accept: "Allow"
  }
}
