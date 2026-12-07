"use client";

import { useCallback, useEffect, useMemo, useState } from "react";
import {
  ChevronDown,
  ChevronRight,
  ClipboardList,
  Folder,
  FolderPlus,
  LoaderCircle,
  Pencil,
  Trash2,
} from "lucide-react";
import type { SupabaseClient } from "@supabase/supabase-js";
import { createClient } from "@/lib/supabase/client";
import { useAuth } from "@/contexts/auth-context";

type FolderRow = {
  id: string;
  name: string;
  parent_id: string | null;
};

type TemplateRow = {
  id: string;
  name: string;
  type: string;
  status: string;
  folder_id: string | null;
};

const card: React.CSSProperties = {
  background: "white",
  border: "1px solid #e2e8f0",
  borderRadius: 14,
  padding: 18,
};

const button: React.CSSProperties = {
  border: "1px solid #cbd5e1",
  borderRadius: 8,
  padding: "8px 11px",
  background: "white",
  cursor: "pointer",
  display: "inline-flex",
  alignItems: "center",
  gap: 7,
  color: "#334155",
  fontSize: 13,
  fontWeight: 600,
};

const selectStyle: React.CSSProperties = {
  padding: 7,
  borderRadius: 7,
  border: "1px solid #cbd5e1",
  background: "white",
  color: "#334155",
};

export default function ChecklistFoldersPage() {
  const { user, isLoading: authLoading, hasRole } = useAuth();
  const canManage = hasRole(["admin", "supervisor"]);
  const [supabase, setSupabase] = useState<SupabaseClient | null>(null);
  const [folders, setFolders] = useState<FolderRow[]>([]);
  const [templates, setTemplates] = useState<TemplateRow[]>([]);
  const [expanded, setExpanded] = useState<Set<string>>(new Set());
  const [loading, setLoading] = useState(true);
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [notice, setNotice] = useState<string | null>(null);

  const loadData = useCallback(async (client: SupabaseClient) => {
    setLoading(true);
    setError(null);

    const [folderResult, templateResult] = await Promise.all([
      client
        .from("checklist_folders")
        .select("id, name, parent_id")
        .order("name"),
      client
        .from("checklist_templates")
        .select("id, name, type, status, folder_id")
        .order("name"),
    ]);

    if (folderResult.error || templateResult.error) {
      setError(
        folderResult.error?.message ||
          templateResult.error?.message ||
          "Could not load folders and checklists.",
      );
      setLoading(false);
      return;
    }

    const folderRows = (folderResult.data || []) as FolderRow[];
    setFolders(folderRows);
    setTemplates((templateResult.data || []) as TemplateRow[]);
    setExpanded(new Set(folderRows.map((folder) => folder.id)));
    setLoading(false);
  }, []);

  useEffect(() => {
    if (
      !process.env.NEXT_PUBLIC_SUPABASE_URL ||
      !process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY
    ) {
      setError(
        "Supabase is not configured in this environment. No folder or checklist data was requested.",
      );
      setLoading(false);
      return;
    }

    const client = createClient();
    setSupabase(client);
    void loadData(client);
  }, [loadData]);

  const folderOptions = useMemo(() => {
    const result: { id: string; label: string }[] = [];

    const visit = (
      parentId: string | null,
      prefix: string,
      ancestors: Set<string>,
    ) => {
      folders
        .filter((folder) => folder.parent_id === parentId)
        .forEach((folder) => {
          if (ancestors.has(folder.id)) return;

          result.push({
            id: folder.id,
            label: `${prefix}${folder.name}`,
          });

          const nextAncestors = new Set(ancestors);
          nextAncestors.add(folder.id);
          visit(folder.id, `${prefix}${folder.name} / `, nextAncestors);
        });
    };

    visit(null, "", new Set());
    return result;
  }, [folders]);

  const childrenOf = (parentId: string | null) =>
    folders.filter((folder) => folder.parent_id === parentId);

  const templatesFor = (folderId: string | null) =>
    templates.filter((template) => template.folder_id === folderId);

  const askName = (title: string, initial = "") =>
    window.prompt(title, initial)?.trim() || "";

  const addFolder = async (parentId: string | null) => {
    if (!supabase || !canManage) return;

    const name = askName(parentId ? "Name this subfolder" : "Name this folder");
    if (!name) return;

    setSaving(true);
    setError(null);
    setNotice(null);

    const { error: insertError } = await supabase
      .from("checklist_folders")
      .insert({
        name,
        parent_id: parentId,
        created_by: user?.id ?? null,
      });

    if (insertError) {
      setError(insertError.message);
    } else {
      setNotice("Folder created.");
      await loadData(supabase);
    }

    setSaving(false);
  };

  const renameFolder = async (folder: FolderRow) => {
    if (!supabase || !canManage) return;

    const name = askName("Rename folder", folder.name);
    if (!name || name === folder.name) return;

    setSaving(true);
    setError(null);
    setNotice(null);

    const { error: updateError } = await supabase
      .from("checklist_folders")
      .update({ name, updated_at: new Date().toISOString() })
      .eq("id", folder.id);

    if (updateError) {
      setError(updateError.message);
    } else {
      setNotice("Folder renamed.");
      await loadData(supabase);
    }

    setSaving(false);
  };

  const deleteFolder = async (folder: FolderRow) => {
    if (!supabase || !canManage) return;

    if (
      folders.some((item) => item.parent_id === folder.id) ||
      templatesFor(folder.id).length > 0
    ) {
      setError(
        "Move or unfile all checklists and subfolders before deleting this folder.",
      );
      setNotice(null);
      return;
    }

    if (!window.confirm(`Delete the empty folder “${folder.name}”?`)) return;

    setSaving(true);
    setError(null);
    setNotice(null);

    const { error: deleteError } = await supabase
      .from("checklist_folders")
      .delete()
      .eq("id", folder.id);

    if (deleteError) {
      setError(deleteError.message);
    } else {
      setNotice("Folder deleted.");
      await loadData(supabase);
    }

    setSaving(false);
  };

  const moveTemplate = async (templateId: string, folderId: string) => {
    if (!supabase || !canManage) return;

    const previous =
      templates.find((item) => item.id === templateId)?.folder_id ?? null;
    const nextFolderId = folderId || null;
    if (previous === nextFolderId) return;

    setTemplates((current) =>
      current.map((item) =>
        item.id === templateId
          ? { ...item, folder_id: nextFolderId }
          : item,
      ),
    );
    setError(null);
    setNotice(null);

    const { error: updateError } = await supabase
      .from("checklist_templates")
      .update({ folder_id: nextFolderId })
      .eq("id", templateId);

    if (updateError) {
      setTemplates((current) =>
        current.map((item) =>
          item.id === templateId
            ? { ...item, folder_id: previous }
            : item,
        ),
      );
      setError(updateError.message);
    } else {
      setNotice("Checklist moved.");
    }
  };

  const renderTemplates = (folderId: string | null) =>
    templatesFor(folderId).map((template) => (
      <div
        key={template.id}
        style={{
          display: "flex",
          alignItems: "center",
          gap: 12,
          padding: "11px 12px",
          margin: "6px 0",
          background: "#f8fafc",
          borderRadius: 9,
          flexWrap: "wrap",
        }}
      >
        <ClipboardList size={17} color="#0057a8" />
        <span
          style={{
            flex: 1,
            minWidth: 180,
            fontWeight: 600,
            color: "#1e293b",
          }}
        >
          {template.name}
        </span>
        <span style={{ color: "#64748b", fontSize: 13 }}>
          {template.type} · {template.status}
        </span>
        {canManage && (
          <label style={{ fontSize: 13, color: "#475569" }}>
            Move to{" "}
            <select
              aria-label={`Move ${template.name} to folder`}
              value={template.folder_id || ""}
              onChange={(event) =>
                void moveTemplate(template.id, event.target.value)
              }
              style={{ ...selectStyle, marginLeft: 6 }}
              disabled={saving}
            >
              <option value="">Unfiled checklists</option>
              {folderOptions.map((option) => (
                <option key={option.id} value={option.id}>
                  {option.label}
                </option>
              ))}
            </select>
          </label>
        )}
      </div>
    ));

  const renderFolder = (
    folder: FolderRow,
    depth = 0,
  ): React.ReactNode => {
    const isExpanded = expanded.has(folder.id);
    const nested = childrenOf(folder.id);

    return (
      <div
        key={folder.id}
        style={{
          marginLeft: depth ? 20 : 0,
          borderLeft: depth ? "2px solid #e2e8f0" : undefined,
          paddingLeft: depth ? 12 : 0,
        }}
      >
        <div
          style={{
            display: "flex",
            alignItems: "center",
            gap: 8,
            padding: "10px 0",
            flexWrap: "wrap",
          }}
        >
          <button
            aria-label={`${isExpanded ? "Collapse" : "Expand"} ${folder.name}`}
            onClick={() =>
              setExpanded((current) => {
                const next = new Set(current);
                if (next.has(folder.id)) {
                  next.delete(folder.id);
                } else {
                  next.add(folder.id);
                }
                return next;
              })
            }
            style={{ ...button, padding: 6 }}
          >
            {isExpanded ? <ChevronDown size={18} /> : <ChevronRight size={18} />}
          </button>
          <Folder size={19} color="#d58b13" />
          <strong style={{ color: "#1e293b", flex: 1 }}>
            {folder.name}
          </strong>
          <span style={{ color: "#64748b", fontSize: 13 }}>
            {templatesFor(folder.id).length} checklist
            {templatesFor(folder.id).length === 1 ? "" : "s"}
          </span>
          {canManage && (
            <>
              <button
                onClick={() => void addFolder(folder.id)}
                style={button}
                title="Add subfolder"
                disabled={saving}
              >
                <FolderPlus size={15} /> Subfolder
              </button>
              <button
                onClick={() => void renameFolder(folder)}
                style={button}
                title="Rename folder"
                disabled={saving}
              >
                <Pencil size={15} /> Rename
              </button>
              <button
                onClick={() => void deleteFolder(folder)}
                style={{ ...button, color: "#b91c1c" }}
                title="Delete empty folder"
                disabled={saving}
              >
                <Trash2 size={15} />
              </button>
            </>
          )}
        </div>

        {isExpanded && (
          <div style={{ padding: "0 0 10px 30px" }}>
            {renderTemplates(folder.id)}
            {nested.map((child) => renderFolder(child, depth + 1))}
          </div>
        )}
      </div>
    );
  };

  if (authLoading) {
    return (
      <main style={{ maxWidth: 1100, margin: "0 auto", padding: 24 }}>
        Checking permissions…
      </main>
    );
  }

  return (
    <main
      style={{
        maxWidth: 1100,
        margin: "0 auto",
        padding: "8px 0 32px",
        color: "#0f172a",
      }}
    >
      <div style={{ marginBottom: 20 }}>
        <p
          style={{
            color: "#0057a8",
            fontWeight: 700,
            fontSize: 12,
            letterSpacing: ".08em",
            margin: "0 0 8px",
          }}
        >
          CHECKLIST LIBRARY
        </p>
        <h1 style={{ fontSize: 29, margin: 0 }}>Organise checklist templates</h1>
        <p style={{ color: "#64748b", margin: "8px 0 0" }}>
          Create folders, nest related folders, and move checklists without changing their contents or history.
        </p>
      </div>

      {!canManage && (
        <div
          role="status"
          style={{
            ...card,
            background: "#fffbeb",
            borderColor: "#fde68a",
            marginBottom: 18,
            color: "#854d0e",
          }}
        >
          Folder management is available to administrators and supervisors. You can view the checklist folders.
        </div>
      )}

      {notice && (
        <p role="status" style={{ color: "#166534", margin: "0 0 12px" }}>
          {notice}
        </p>
      )}

      {error && (
        <div
          role="alert"
          style={{
            ...card,
            background: "#fef2f2",
            borderColor: "#fecaca",
            color: "#991b1b",
            marginBottom: 18,
          }}
        >
          {error}
        </div>
      )}

      <div
        style={{
          ...card,
          background: "#eff6ff",
          borderColor: "#bfdbfe",
          marginBottom: 18,
          color: "#1e40af",
        }}
      >
        Folder placement is saved to the checklist template. Moving or unfiling a checklist does not alter its definition or completion history.
      </div>

      <section style={card}>
        <div
          style={{
            display: "flex",
            alignItems: "center",
            justifyContent: "space-between",
            gap: 12,
            flexWrap: "wrap",
            borderBottom: "1px solid #e2e8f0",
            paddingBottom: 16,
            marginBottom: 12,
          }}
        >
          <div>
            <h2 style={{ margin: 0, fontSize: 19 }}>Folders and checklists</h2>
            <p style={{ margin: "5px 0 0", color: "#64748b", fontSize: 13 }}>
              Folders can contain nested folders; deleting a non-empty folder is blocked.
            </p>
          </div>
          {canManage && (
            <button
              onClick={() => void addFolder(null)}
              style={{
                ...button,
                color: "white",
                background: "#0057a8",
                borderColor: "#0057a8",
              }}
              disabled={saving}
            >
              <FolderPlus size={16} /> New folder
            </button>
          )}
        </div>

        {loading ? (
          <p
            style={{
              display: "flex",
              alignItems: "center",
              gap: 8,
              color: "#64748b",
            }}
          >
            <LoaderCircle size={16} /> Loading folders and checklists…
          </p>
        ) : (
          <>
            {childrenOf(null).map((folder) => renderFolder(folder))}
            {folders.length === 0 && (
              <p style={{ color: "#64748b" }}>
                No folders yet. Existing checklists appear under Unfiled.
              </p>
            )}
            <div
              style={{
                marginTop: 16,
                paddingTop: 14,
                borderTop: "1px solid #e2e8f0",
              }}
            >
              <h3
                style={{
                  display: "flex",
                  alignItems: "center",
                  gap: 8,
                  fontSize: 15,
                  margin: "0 0 6px",
                }}
              >
                <Folder size={16} /> Unfiled checklists
              </h3>
              {renderTemplates(null)}
            </div>
          </>
        )}
      </section>
    </main>
  );
}
