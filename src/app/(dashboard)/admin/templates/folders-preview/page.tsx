"use client";

import { useMemo, useState } from "react";
import { ChevronDown, ChevronRight, ClipboardList, Folder, FolderPlus, Pencil, Plus, Trash2 } from "lucide-react";

type FolderRow = { id: string; name: string; parentId: string | null };
type TemplateRow = { id: string; name: string; type: string; status: "Active" | "Draft"; folderId: string | null };

const initialFolders: FolderRow[] = [
  { id: "f-safety", name: "Safety", parentId: null },
  { id: "f-daily", name: "Daily Checks", parentId: "f-safety" },
  { id: "f-cnc", name: "CNC", parentId: null },
  { id: "f-startup", name: "Start-up", parentId: "f-cnc" },
  { id: "f-tools", name: "Tool Checks", parentId: "f-startup" },
];
const initialTemplates: TemplateRow[] = [
  { id: "t-1", name: "Daily Machine Safety Check", type: "Safety", status: "Active", folderId: "f-daily" },
  { id: "t-2", name: "CNC Pre-Run Inspection", type: "Pre-run", status: "Active", folderId: "f-startup" },
  { id: "t-3", name: "Press Shutdown Checklist", type: "Shutdown", status: "Draft", folderId: null },
];

const card: React.CSSProperties = { background: "white", border: "1px solid #e2e8f0", borderRadius: 14, padding: 18 };
const button: React.CSSProperties = { border: "1px solid #cbd5e1", borderRadius: 8, padding: "8px 11px", background: "white", cursor: "pointer", display: "inline-flex", alignItems: "center", gap: 7, color: "#334155", fontWeight: 600 };

export default function FolderPreviewPage() {
  const [folders, setFolders] = useState(initialFolders);
  const [templates, setTemplates] = useState(initialTemplates);
  const [expanded, setExpanded] = useState<Set<string>>(new Set(initialFolders.map((folder) => folder.id)));
  const [newChecklistFolder, setNewChecklistFolder] = useState<string>("");

  const childrenOf = (parentId: string | null) => folders.filter((folder) => folder.parentId === parentId);
  const templatesFor = (folderId: string | null) => templates.filter((template) => template.folderId === folderId);
  const folderOptions = useMemo(() => {
    const result: { id: string; label: string }[] = [];
    const visit = (parentId: string | null, prefix: string) => {
      folders.filter((folder) => folder.parentId === parentId).forEach((folder) => {
        result.push({ id: folder.id, label: `${prefix}${folder.name}` });
        visit(folder.id, `${prefix}${folder.name} / `);
      });
    };
    visit(null, "");
    return result;
  }, [folders]);

  const addFolder = (parentId: string | null) => {
    const name = window.prompt(parentId ? "Name this subfolder" : "Name this folder")?.trim();
    if (!name) return;
    const id = `folder-${Date.now()}`;
    setFolders((current) => [...current, { id, name, parentId }]);
    setExpanded((current) => new Set([...current, ...(parentId ? [parentId] : []), id]));
  };
  const renameFolder = (folder: FolderRow) => {
    const name = window.prompt("Rename folder", folder.name)?.trim();
    if (name) setFolders((current) => current.map((item) => item.id === folder.id ? { ...item, name } : item));
  };
  const deleteFolder = (folder: FolderRow) => {
    if (folders.some((item) => item.parentId === folder.id) || templatesFor(folder.id).length > 0) {
      window.alert("This folder must be empty and have no subfolders before it can be deleted.");
      return;
    }
    if (window.confirm(`Delete the empty folder “${folder.name}”?`)) {
      setFolders((current) => current.filter((item) => item.id !== folder.id));
    }
  };
  const moveTemplate = (templateId: string, folderId: string) => {
    setTemplates((current) => current.map((item) => item.id === templateId ? { ...item, folderId: folderId || null } : item));
  };
  const addSampleChecklist = () => {
    const name = window.prompt("Name the sample checklist")?.trim();
    if (!name) return;
    setTemplates((current) => [...current, { id: `template-${Date.now()}`, name, type: "New checklist", status: "Draft", folderId: newChecklistFolder || null }]);
  };

  const renderTemplates = (folderId: string | null) => templatesFor(folderId).map((template) => (
    <div key={template.id} style={{ display: "flex", alignItems: "center", gap: 12, padding: "11px 12px", margin: "6px 0", background: "#f8fafc", borderRadius: 9, flexWrap: "wrap" }}>
      <ClipboardList size={17} color="#0057a8" />
      <span style={{ flex: 1, minWidth: 180, fontWeight: 600, color: "#1e293b" }}>{template.name}</span>
      <span style={{ color: "#64748b", fontSize: 13 }}>{template.type} · {template.status}</span>
      <label style={{ fontSize: 13, color: "#475569" }}>
        Move to{" "}
        <select aria-label={`Move ${template.name} to folder`} value={template.folderId || ""} onChange={(event) => moveTemplate(template.id, event.target.value)} style={{ marginLeft: 6, padding: 7, borderRadius: 7, border: "1px solid #cbd5e1", background: "white" }}>
          <option value="">Unfiled checklists</option>
          {folderOptions.map((option) => <option key={option.id} value={option.id}>{option.label}</option>)}
        </select>
      </label>
    </div>
  ));

  const renderFolder = (folder: FolderRow, depth = 0): React.ReactNode => {
    const isExpanded = expanded.has(folder.id);
    const nested = childrenOf(folder.id);
    return (
      <div key={folder.id} style={{ marginLeft: depth ? 20 : 0, borderLeft: depth ? "2px solid #e2e8f0" : undefined, paddingLeft: depth ? 12 : 0 }}>
        <div style={{ display: "flex", alignItems: "center", gap: 8, padding: "10px 0", flexWrap: "wrap" }}>
          <button aria-label={`${isExpanded ? "Collapse" : "Expand"} ${folder.name}`} onClick={() => setExpanded((current) => { const next = new Set(current); next.has(folder.id) ? next.delete(folder.id) : next.add(folder.id); return next; })} style={{ ...button, border: 0, padding: 5 }}>
            {isExpanded ? <ChevronDown size={18} /> : <ChevronRight size={18} />}
          </button>
          <Folder size={19} color="#d58b13" />
          <strong style={{ color: "#1e293b", flex: 1 }}>{folder.name}</strong>
          <span style={{ color: "#64748b", fontSize: 13 }}>{templatesFor(folder.id).length} checklist{templatesFor(folder.id).length === 1 ? "" : "s"}</span>
          <button onClick={() => addFolder(folder.id)} style={button} title="Add subfolder"><FolderPlus size={15} /> Subfolder</button>
          <button onClick={() => renameFolder(folder)} style={button} title="Rename folder"><Pencil size={15} /> Rename</button>
          <button onClick={() => deleteFolder(folder)} style={{ ...button, color: "#b91c1c" }} title="Delete empty folder"><Trash2 size={15} /></button>
        </div>
        {isExpanded && <div style={{ padding: "0 0 10px 30px" }}>{renderTemplates(folder.id)}{nested.map((child) => renderFolder(child, depth + 1))}</div>}
      </div>
    );
  };

  return (
    <main style={{ maxWidth: 1100, margin: "0 auto", padding: "8px 0 32px", color: "#0f172a" }}>
      <div style={{ marginBottom: 20 }}>
        <p style={{ color: "#b45309", fontWeight: 700, fontSize: 12, letterSpacing: ".08em", margin: "0 0 8px" }}>INTERACTIVE PREVIEW · MOCK DATA ONLY</p>
        <h1 style={{ fontSize: 29, margin: 0 }}>Organise checklist templates</h1>
        <p style={{ color: "#64748b", margin: "8px 0 0" }}>Create folders, nest related folders, and move checklists without changing their contents.</p>
      </div>
      <div style={{ ...card, background: "#fffbeb", borderColor: "#fde68a", marginBottom: 18, color: "#854d0e" }}>
        This prototype stores edits only in this page’s temporary browser state. They are not saved to Supabase and will reset when the page reloads.
      </div>
      <section style={card}>
        <div style={{ display: "flex", alignItems: "center", justifyContent: "space-between", gap: 12, flexWrap: "wrap", borderBottom: "1px solid #e2e8f0", paddingBottom: 16, marginBottom: 12 }}>
          <div><h2 style={{ margin: 0, fontSize: 19 }}>Folders and checklists</h2><p style={{ margin: "5px 0 0", color: "#64748b", fontSize: 13 }}>Folders can contain any number of nested levels.</p></div>
          <button onClick={() => addFolder(null)} style={{ ...button, color: "white", background: "#0057a8", borderColor: "#0057a8" }}><FolderPlus size={16} /> New folder</button>
        </div>
        {childrenOf(null).map((folder) => renderFolder(folder))}
        <div style={{ marginTop: 16, paddingTop: 14, borderTop: "1px solid #e2e8f0" }}>
          <h3 style={{ display: "flex", alignItems: "center", gap: 8, fontSize: 15, margin: "0 0 6px" }}><Folder size={16} /> Unfiled checklists</h3>
          {renderTemplates(null)}
          <div style={{ display: "flex", gap: 10, flexWrap: "wrap", alignItems: "center", marginTop: 10 }}>
            <button onClick={addSampleChecklist} style={{ ...button, color: "white", background: "#0057a8", borderColor: "#0057a8" }}><Plus size={15} /> Add sample checklist</button>
            <label style={{ fontSize: 13, color: "#64748b" }}>Place new sample in{" "}
              <select value={newChecklistFolder} onChange={(event) => setNewChecklistFolder(event.target.value)} style={{ padding: 7, borderRadius: 7, border: "1px solid #cbd5e1", background: "white" }}>
                <option value="">Unfiled</option>{folderOptions.map((option) => <option key={option.id} value={option.id}>{option.label}</option>)}
              </select>
            </label>
          </div>
        </div>
      </section>
    </main>
  );
}
