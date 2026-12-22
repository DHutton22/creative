import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import vm from "node:vm";
import ts from "typescript";
import { compatibleMachines, isMaintenanceCentre } from "../src/lib/checklist/start.ts";
import { matchesSearch } from "../src/lib/checklist/browse.ts";

const source = readFileSync(new URL("../src/components/checklist-start.tsx", import.meta.url), "utf8");
const result = ts.transpileModule(source, {
  compilerOptions: { module: ts.ModuleKind.CommonJS, jsx: ts.JsxEmit.ReactJSX, target: ts.ScriptTarget.ES2022 },
  reportDiagnostics: true,
});
assert.equal(result.diagnostics.length, 0, result.diagnostics.map(d => ts.flattenDiagnosticMessageText(d.messageText, " ")).join("\n"));
const compiled = result.outputText;

const data = {
  machines: [
    { id: "m1", name: "Press 1", work_centre_id: "north" },
    { id: "m2", name: "Press 2", work_centre_id: "north" },
    { id: "m3", name: "Drill", work_centre_id: "south" },
  ],
  templates: [
    { id: "generic", name: "General check", type: "safety", machine_id: null, work_centre_id: "north", frequency: "daily", folder_id: "child" },
    { id: "specific", name: "Drill check", type: "maintenance", machine_id: "m3", work_centre_id: "south", frequency: "once", folder_id: "child" },
    { id: "none", name: "Unavailable check", type: "maintenance", machine_id: "missing", work_centre_id: null, frequency: "once", folder_id: null },
  ],
  folders: [{ id: "root", name: "Maintenance", parent_id: null }, { id: "child", name: "Daily", parent_id: "root" }],
};

function harness(props) {
  const states = [];
  let cursor = 0;
  let effect;
  let effectStarted = false;
  const posts = [];
  const routes = [];
  const jsx = (type, props) => ({ type, props: props || {} });
  const exported = {};
  vm.runInNewContext(compiled, {
    exports: exported, AbortController, setTimeout, clearTimeout, console,
    fetch: async (_url, options) => {
      if (options.method === "POST") {
        posts.push(JSON.parse(options.body));
        return { ok: true, json: async () => ({ runId: "run-1" }) };
      }
      return { ok: true, json: async () => data };
    },
    require(name) {
      if (name === "react/jsx-runtime") return { jsx, jsxs: jsx, Fragment: "fragment" };
      if (name === "react") return {
        useState(initial) {
          const index = cursor++;
          if (!(index in states)) states[index] = initial;
          return [states[index], value => { states[index] = value; }];
        },
        useEffect(callback) { if (!effectStarted) effect = callback; },
      };
      if (name === "next/navigation") return { useRouter: () => ({ push: path => routes.push(path) }) };
      if (name === "next/link") return { default: "a" };
      if (name === "@/contexts/auth-context") return { useAuth: () => ({ user: { name: "Operator" } }) };
      if (name === "@/lib/checklist/start") return { compatibleMachines };
      if (name === "@/lib/checklist/browse") return { matchesSearch };
      throw new Error(`Unexpected import: ${name}`);
    },
  });
  const render = () => { cursor = 0; return exported.ChecklistStart(props); };
  return {
    posts, routes, render,
    async load() {
      render();
      effectStarted = true;
      effect();
      await new Promise(resolve => setImmediate(resolve));
      return render();
    },
  };
}

function text(node) {
  if (node == null || typeof node === "boolean") return "";
  if (Array.isArray(node)) return node.map(text).join("");
  return typeof node === "object" ? text(node.props.children) : String(node);
}

function findButton(node, label) {
  if (node == null || typeof node !== "object") return null;
  if (Array.isArray(node)) return node.map(child => findButton(child, label)).find(Boolean) ?? null;
  if (node.type === "button" && text(node).includes(label)) return node;
  return findButton(node.props.children, label);
}

test("folder-first browsing prompts only for compatible machines and starts the chosen run", async () => {
  const view = harness({ onChangeWorkCentre() {} });
  let tree = await view.load();
  assert.ok(findButton(tree, "Maintenance"));
  assert.equal(findButton(tree, "Press 1"), null);
  findButton(tree, "Maintenance").props.onClick();
  tree = view.render();
  findButton(tree, "Daily").props.onClick();
  tree = view.render();
  assert.ok(findButton(tree, "General check"));
  findButton(tree, "General check").props.onClick();
  tree = view.render();
  assert.ok(findButton(tree, "Press 1"));
  assert.ok(findButton(tree, "Press 2"));
  assert.equal(findButton(tree, "Drill"), null);
  findButton(tree, "Press 2").props.onClick();
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(view.posts[0].templateId, "generic");
  assert.equal(view.posts[0].machineId, "m2");
  assert.equal(view.routes[0], "/checklists/run-1/run");
});

test("specific machines start automatically; unavailable machines are explained", async () => {
  const view = harness({ onChangeWorkCentre() {} });
  let tree = await view.load();
  findButton(tree, "Drill check").props.onClick();
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(view.posts[0].machineId, "m3");
  assert.equal(view.posts[0].templateId, "specific");

  const unavailable = harness({ onChangeWorkCentre() {} });
  tree = await unavailable.load();
  findButton(tree, "Unavailable check").props.onClick();
  tree = unavailable.render();
  assert.match(text(tree), /No compatible machines/);
  assert.equal(unavailable.posts.length, 0);
  findButton(tree, "Back to checklists").props.onClick();
  assert.ok(findButton(unavailable.render(), "Unavailable check"));
});

test("other work centres retain machine-first selection and filtering", async () => {
  const view = harness({});
  let tree = await view.load();
  assert.ok(findButton(tree, "Press 1"));
  assert.equal(findButton(tree, "General check"), null);
  findButton(tree, "Press 1").props.onClick();
  tree = view.render();
  assert.ok(findButton(tree, "General check"));
  assert.equal(findButton(tree, "Drill check"), null);
  assert.equal(isMaintenanceCentre("Production"), false);
});

test("direct checklist links select only the compatible requested template", async () => {
  const view = harness({ preselectedMachineId: "m1", preselectedTemplateId: "generic" });
  const tree = await view.load();
  assert.ok(findButton(tree, "General check"));
  assert.equal(findButton(tree, "Drill check"), null);
  const incompatible = harness({ preselectedMachineId: "m1", preselectedTemplateId: "specific" });
  assert.equal(findButton(await incompatible.load(), "Drill check"), null);
});
