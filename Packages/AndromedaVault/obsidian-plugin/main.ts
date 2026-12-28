import { App, ItemView, Modal, Notice, Plugin, TFile, TFolder, WorkspaceLeaf } from "obsidian";

import andromedaIcon from "../../../web/public/andromeda-icon.png";

const VIEW = "andromeda-vault-browser";
const GENERATED = "Andromeda-Generated/";
const HUMAN = "Andromeda-Human";

class VaultBrowser extends ItemView {
    constructor(leaf: WorkspaceLeaf) { super(leaf); }
    getViewType(): string { return VIEW; }
    getDisplayText(): string { return "Andromeda Vault"; }
    getIcon(): string { return "orbit"; }

    /** Render local note names only; no private ledger, inference or network access. */
    async onOpen(): Promise<void> { this.render(); }
    async onClose(): Promise<void> { this.contentEl.empty(); }

    private render(): void {
        const el = this.contentEl;
        el.empty();
        el.createEl("img", { attr: { src: andromedaIcon, alt: "Andromeda", width: "56", height: "56" } });
        el.createEl("h2", { text: "Andromeda Vault" });
        el.createEl("p", { text: "Browse generated notes and human contributions in this vault." });
        const search = el.createEl("input", { type: "search", placeholder: "Filter note names" });
        search.setAttribute("aria-label", "Filter vault notes");
        const results = el.createDiv();
        const refresh = () => {
            results.empty();
            const q = search.value.trim().toLocaleLowerCase();
            const files = this.app.vault.getMarkdownFiles().filter(f =>
                (f.path.startsWith(GENERATED) || f.path.startsWith(HUMAN + "/")) &&
                f.basename.toLocaleLowerCase().includes(q)
            ).sort((a, b) => a.path.localeCompare(b.path));
            results.createEl("p", { text: files.length + " matching notes" });
            for (const file of files.slice(0, 200)) {
                const button = results.createEl("button", { text: file.basename });
                button.setAttribute("aria-label", "Open " + file.path);
                button.addEventListener("click", () => {
                    void this.app.workspace.getLeaf(false).openFile(file).catch(() => new Notice("Could not open note."));
                });
                results.createEl("br");
            }
            if (files.length > 200) results.createEl("p", { text: "Showing first 200; narrow the filter." });
        };
        search.addEventListener("input", refresh);
        el.createEl("button", { text: "Refresh" }).addEventListener("click", refresh);
        refresh();
    }
}

class CaptureModal extends Modal {
    constructor(app: App) { super(app); }

    /** Explicit human capture into a new note; never overwrite generated or existing notes. */
    onOpen(): void {
        const el = this.contentEl;
        el.createEl("h2", { text: "Capture a thought" });
        el.createEl("p", { text: "Saved in this vault. If the vault is synced, this note may sync too. Do not enter credentials or sensitive material unless the vault is appropriate." });
        const body = el.createEl("textarea", { placeholder: "Decision, idea, evidence, or next step" });
        body.setAttribute("aria-label", "Note contents");
        const save = el.createEl("button", { text: "Save new note" });
        save.addEventListener("click", () => {
            if (!body.value.trim()) { new Notice("Enter a note first."); return; }
            save.disabled = true;
            void this.capture(body.value).then(() => this.close()).catch(() => {
                new Notice("Capture failed; existing notes were not intentionally changed.");
                save.disabled = false;
            });
        });
    }

    private async capture(text: string): Promise<void> {
        const vault = this.app.vault;
        if (!vault.getAbstractFileByPath(HUMAN)) await vault.createFolder(HUMAN);
        if (!(vault.getAbstractFileByPath(HUMAN) instanceof TFolder)) throw new Error("Invalid capture directory");
        const stamp = new Date().toISOString().replace(/[:.]/g, "-");
        const file: TFile = await vault.create(HUMAN + "/capture-" + stamp + ".md",
            "# Human capture\n\n" + text + "\n");
        new Notice("Captured " + file.basename);
    }
    onClose(): void { this.contentEl.empty(); }
}

export default class AndromedaVaultPlugin extends Plugin {
    /** Register user-invoked UI only. No background jobs. */
    onload(): void {
        this.registerView(VIEW, leaf => new VaultBrowser(leaf));
        this.addCommand({ id: "open-browser", name: "Browse vault notes", callback: () => {
            void this.openBrowser().catch(() => new Notice("Could not open Vault browser."));
        } });
        this.addCommand({ id: "capture", name: "Capture a human note", callback: () => new CaptureModal(this.app).open() });
        this.addRibbonIcon("orbit", "Andromeda Vault", () => {
            void this.openBrowser().catch(() => new Notice("Could not open Vault browser."));
        });
    }
    private async openBrowser(): Promise<void> {
        const existing = this.app.workspace.getLeavesOfType(VIEW)[0];
        const leaf = existing ?? this.app.workspace.getRightLeaf(false);
        if (!leaf) throw new Error("No workspace leaf");
        if (!existing) await leaf.setViewState({ type: VIEW, active: true });
        await this.app.workspace.revealLeaf(leaf);
    }
}
