# Conversation preview — phase 2

The library now accepts a selected conversation ID and a local conversations.json payload via ConversationImporter.preview(data:conversationID:). It follows current_node through parent pointers and returns only plain text user/assistant turns in chronological branch order. Alternate branches, attachments, tool calls and other content are omitted and counted at node level. It does not scan directories, access ChatGPT accounts, write to disk, classify visibility, or export transcripts. The preview may contain secrets: keep it private and do not log it or pass it to the public-only exporter. Source IDs support downstream deduplication but no persistent ingestion ledger exists yet.

HandoffTemplate.render() supplies a blank review checklist, not automatic summarization. Agents must verify decisions and evidence before filling it.

Next: explicit local-private storage and review policy, stable source-ID ledger, artifact import, user-facing CLI commands, and cross-device validation. Do not change visibility to bypass the exporter. Tests are synthetic; real export variants require authorized local validation.
