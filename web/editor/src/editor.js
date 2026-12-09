import { EditorState, Compartment } from "@codemirror/state";
import {
  EditorView,
  keymap,
  lineNumbers,
  highlightActiveLine,
  highlightActiveLineGutter,
  highlightSpecialChars,
  drawSelection,
  dropCursor,
  rectangularSelection,
  crosshairCursor,
  placeholder,
} from "@codemirror/view";
import {
  defaultKeymap,
  history,
  historyKeymap,
  indentWithTab,
  undo,
  redo,
  selectAll,
} from "@codemirror/commands";
import {
  searchKeymap,
  highlightSelectionMatches,
  openSearchPanel,
} from "@codemirror/search";
import {
  bracketMatching,
  indentOnInput,
  indentUnit,
  syntaxHighlighting,
  HighlightStyle,
  StreamLanguage,
  LanguageSupport,
  foldGutter,
} from "@codemirror/language";
import {
  autocompletion,
  closeBrackets,
  closeBracketsKeymap,
  completionKeymap,
} from "@codemirror/autocomplete";
import { lintKeymap, linter, setDiagnostics } from "@codemirror/lint";
import { tags as t } from "@lezer/highlight";

import { javascript } from "@codemirror/lang-javascript";
import { html } from "@codemirror/lang-html";
import { css } from "@codemirror/lang-css";
import { python } from "@codemirror/lang-python";
import { java } from "@codemirror/lang-java";
import { cpp } from "@codemirror/lang-cpp";
import { rust } from "@codemirror/lang-rust";
import { json, jsonParseLinter } from "@codemirror/lang-json";
import { markdown } from "@codemirror/lang-markdown";
import { yaml } from "@codemirror/lang-yaml";
import { php } from "@codemirror/lang-php";
import { go } from "@codemirror/lang-go";
import { sql } from "@codemirror/lang-sql";
import { xml } from "@codemirror/lang-xml";
import { shell } from "@codemirror/legacy-modes/mode/shell";

// ---------------------------------------------------------------------------
// Bridge

function post(message) {
  try {
    if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.editor) {
      window.webkit.messageHandlers.editor.postMessage(message);
    }
  } catch (error) {
    // Never let a bridge failure break typing.
    console.log("bridge error", String(error));
  }
}

// ---------------------------------------------------------------------------
// Themes

const darkHighlight = HighlightStyle.define([
  { tag: [t.keyword, t.moduleKeyword, t.controlKeyword], color: "#c792ea" },
  { tag: [t.string, t.special(t.string)], color: "#c3e88d" },
  { tag: [t.number, t.bool, t.null, t.atom], color: "#f78c6c" },
  { tag: [t.comment, t.lineComment, t.blockComment], color: "#5f6b80", fontStyle: "italic" },
  { tag: [t.function(t.variableName), t.function(t.propertyName)], color: "#82aaff" },
  { tag: [t.typeName, t.className, t.namespace], color: "#ffcb6b" },
  { tag: [t.operator, t.punctuation], color: "#89ddff" },
  { tag: [t.propertyName], color: "#82aaff" },
  { tag: [t.tagName], color: "#f07178" },
  { tag: [t.attributeName], color: "#ffcb6b" },
  { tag: [t.heading], color: "#e9edf6", fontWeight: "700" },
  { tag: [t.link, t.url], color: "#82aaff", textDecoration: "underline" },
  { tag: [t.meta, t.annotation], color: "#a6accd" },
  { tag: [t.definition(t.variableName)], color: "#e9edf6" },
  { tag: [t.variableName], color: "#e9edf6" },
  { tag: [t.invalid], color: "#ff5370" },
]);

const lightHighlight = HighlightStyle.define([
  { tag: [t.keyword, t.moduleKeyword, t.controlKeyword], color: "#a626a4" },
  { tag: [t.string, t.special(t.string)], color: "#3f8f3a" },
  { tag: [t.number, t.bool, t.null, t.atom], color: "#986801" },
  { tag: [t.comment, t.lineComment, t.blockComment], color: "#8a93a6", fontStyle: "italic" },
  { tag: [t.function(t.variableName), t.function(t.propertyName)], color: "#4078f2" },
  { tag: [t.typeName, t.className, t.namespace], color: "#b07d12" },
  { tag: [t.operator, t.punctuation], color: "#0184bc" },
  { tag: [t.propertyName], color: "#2f6cd8" },
  { tag: [t.tagName], color: "#d1495b" },
  { tag: [t.attributeName], color: "#b07d12" },
  { tag: [t.heading], color: "#131722", fontWeight: "700" },
  { tag: [t.link, t.url], color: "#2f6cd8", textDecoration: "underline" },
  { tag: [t.meta, t.annotation], color: "#6b7488" },
  { tag: [t.definition(t.variableName)], color: "#131722" },
  { tag: [t.variableName], color: "#131722" },
  { tag: [t.invalid], color: "#d63a4c" },
]);

const darkTheme = EditorView.theme(
  {
    "&": { color: "#e9edf6", backgroundColor: "#0c0f16" },
    ".cm-content": { caretColor: "#7c93ff" },
    "&.cm-focused .cm-cursor": { borderLeftColor: "#7c93ff" },
    "&.cm-focused .cm-selectionBackground, .cm-selectionBackground, .cm-content ::selection": {
      backgroundColor: "rgba(124, 147, 255, 0.26)",
    },
    "&.cm-focused": { outline: "none" },
    ".cm-gutters": { backgroundColor: "#0c0f16", color: "#5d6679", border: "none" },
    ".cm-activeLineGutter": { backgroundColor: "rgba(255,255,255,0.04)", color: "#e9edf6" },
    ".cm-activeLine": { backgroundColor: "rgba(255,255,255,0.035)" },
  },
  { dark: true }
);

const lightTheme = EditorView.theme(
  {
    "&": { color: "#131722", backgroundColor: "#ffffff" },
    ".cm-content": { caretColor: "#4b63e8" },
    "&.cm-focused .cm-cursor": { borderLeftColor: "#4b63e8" },
    "&.cm-focused .cm-selectionBackground, .cm-selectionBackground, .cm-content ::selection": {
      backgroundColor: "rgba(75, 99, 232, 0.18)",
    },
    "&.cm-focused": { outline: "none" },
    ".cm-gutters": { backgroundColor: "#ffffff", color: "#9aa3b5", border: "none" },
    ".cm-activeLineGutter": { backgroundColor: "rgba(20,30,60,0.04)", color: "#131722" },
    ".cm-activeLine": { backgroundColor: "rgba(20,30,60,0.04)" },
  },
  { dark: false }
);

// ---------------------------------------------------------------------------
// Languages

const swiftKeywords = new Set([
  "actor", "any", "as", "associatedtype", "async", "await", "break", "case", "catch", "class",
  "continue", "convenience", "default", "defer", "deinit", "do", "dynamic", "else", "enum",
  "extension", "fallthrough", "false", "fileprivate", "final", "for", "func", "get", "guard",
  "if", "import", "in", "indirect", "init", "inout", "internal", "is", "isolated", "lazy", "let",
  "mutating", "nil", "nonisolated", "open", "operator", "optional", "override", "private",
  "protocol", "public", "repeat", "required", "rethrows", "return", "self", "Self", "set",
  "some", "static", "struct", "subscript", "super", "switch", "throw", "throws", "true", "try",
  "typealias", "var", "where", "while", "willSet", "didSet", "weak", "unowned", "consume",
  "borrowing", "consuming", "macro", "package",
]);

const swiftTypes = new Set([
  "Any", "AnyObject", "Array", "Bool", "Character", "Data", "Date", "Dictionary", "Double",
  "Error", "Float", "Int", "Int8", "Int16", "Int32", "Int64", "Never", "Optional", "Result",
  "Set", "String", "Substring", "URL", "UInt", "UUID", "Void", "Codable", "Identifiable",
  "ObservableObject", "View", "Publisher", "Hashable", "Equatable", "Sendable", "MainActor",
]);

const swiftMode = StreamLanguage.define({
  name: "swift",
  startState: () => ({ blockComment: false }),
  token(stream, state) {
    if (state.blockComment) {
      if (stream.match("*/")) state.blockComment = false;
      else stream.next();
      return "comment";
    }
    if (stream.eatSpace()) return null;
    if (stream.match("//") || stream.match("#if") || stream.match("#else") || stream.match("#endif")) {
      stream.skipToEnd();
      return "comment";
    }
    if (stream.match("/*")) {
      state.blockComment = true;
      return "comment";
    }
    if (stream.match(/^"(?:[^"\\]|\\.)*"?/)) return "string";
    if (stream.match(/^@[A-Za-z_][\w]*/)) return "meta";
    if (stream.match(/^#(?:available|selector|colorLiteral|imageLiteral|file|line|function)\b/)) return "meta";
    if (stream.match(/^0x[0-9a-fA-F_]+|^0b[01_]+|^\d[\d_]*(?:\.\d+)?(?:[eE][+-]?\d+)?/)) return "number";
    if (stream.match(/^[A-Za-z_][\w]*/)) {
      const word = stream.current();
      if (swiftKeywords.has(word)) return "keyword";
      if (swiftTypes.has(word)) return "typeName";
      if (stream.peek() === "(") return "function";
      return "variableName";
    }
    if (stream.match(/^(?:->|==|!=|<=|>=|&&|\|\||[+\-*/%=<>!&|^~?])/)) return "operator";
    stream.next();
    return null;
  },
  languageData: {
    commentTokens: { line: "//", block: { open: "/*", close: "*/" } },
    indentOnInput: /^\s*[}\])]$/,
  },
});

function languageExtension(id) {
  switch (id) {
    case "javascript": return javascript();
    case "typescript": return javascript({ typescript: true });
    case "html": return html();
    case "css": return css();
    case "scss": return css();
    case "python": return python();
    case "java": return java();
    case "c": return cpp();
    case "cpp": return cpp();
    case "rust": return rust();
    case "json": return json();
    case "markdown": return markdown();
    case "yaml": return yaml();
    case "php": return php();
    case "go": return go();
    case "shell": return new LanguageSupport(StreamLanguage.define(shell));
    case "sql": return sql();
    case "xml": return xml();
    case "swift": return new LanguageSupport(swiftMode);
    default: return [];
  }
}

// ---------------------------------------------------------------------------
// State

const languageConf = new Compartment();
const gutterConf = new Compartment();
const wrapConf = new Compartment();
const themeConf = new Compartment();
const highlightConf = new Compartment();
const tabConf = new Compartment();
const readOnlyConf = new Compartment();
const activeLineConf = new Compartment();
const specialCharsConf = new Compartment();
const lintConf = new Compartment();
const fontConf = new Compartment();

let view = null;
let currentPath = "";
let suppressChange = false;
let changeTimer = null;
let settings = {
  fontSize: 13,
  tabSize: 4,
  insertSpaces: true,
  wordWrap: false,
  lineNumbers: true,
  highlightActiveLine: true,
  showInvisibles: false,
};

function tabExtension() {
  return [
    EditorState.tabSize.of(settings.tabSize),
    indentUnit.of(settings.insertSpaces ? " ".repeat(settings.tabSize) : "\t"),
    keymap.of([indentWithTab]),
  ];
}

function fontSizeTheme() {
  return EditorView.theme({
    "&": { fontSize: `${settings.fontSize}px` },
    ".cm-content": { fontSize: `${settings.fontSize}px` },
    ".cm-gutters": { fontSize: `${Math.max(9, settings.fontSize - 2)}px` },
  });
}

function makeExtensions(languageId, readOnly) {
  return [
    gutterConf.of(settings.lineNumbers ? [lineNumbers(), highlightActiveLineGutter(), foldGutter()] : []),
    languageConf.of(languageExtension(languageId)),
    wrapConf.of(settings.wordWrap ? EditorView.lineWrapping : []),
    themeConf.of(darkTheme),
    highlightConf.of(syntaxHighlighting(darkHighlight)),
    activeLineConf.of(settings.highlightActiveLine ? highlightActiveLine() : []),
    specialCharsConf.of(settings.showInvisibles ? highlightSpecialChars() : []),
    lintConf.of([]),
    tabConf.of(tabExtension()),
    readOnlyConf.of(readOnly ? [EditorState.readOnly.of(true), EditorView.editable.of(false)] : []),
    fontConf.of(fontSizeTheme()),
    history(),
    drawSelection(),
    dropCursor(),
    rectangularSelection(),
    crosshairCursor(),
    EditorState.allowMultipleSelections.of(true),
    indentOnInput(),
    bracketMatching(),
    closeBrackets(),
    autocompletion({ activateOnTyping: true, closeOnBlur: true }),
    highlightSelectionMatches(),
    placeholder("Start typing…"),
    EditorView.contentAttributes.of({
      autocorrect: "off",
      autocapitalize: "off",
      spellcheck: "false",
      "data-gramm": "false",
    }),
    keymap.of([
      ...closeBracketsKeymap,
      ...defaultKeymap,
      ...historyKeymap,
      ...searchKeymap,
      ...completionKeymap,
      ...lintKeymap,
    ]),
    EditorView.updateListener.of((update) => {
      if (update.docChanged) {
        scheduleChange();
      }
      if (update.docChanged || update.selectionSet) {
        reportCursor();
      }
    }),
    EditorView.domEventHandlers({
      blur: () => {
        flushChange();
        return false;
      },
    }),
  ];
}

function createState(content, languageId, readOnly) {
  return EditorState.create({
    doc: content,
    extensions: makeExtensions(languageId, readOnly),
  });
}

function scheduleChange() {
  if (suppressChange) return;
  if (changeTimer) clearTimeout(changeTimer);
  changeTimer = setTimeout(flushChange, 140);
}

function flushChange() {
  if (!view || suppressChange) return;
  if (changeTimer) {
    clearTimeout(changeTimer);
    changeTimer = null;
  }
  post({ type: "change", path: currentPath, content: view.state.doc.toString() });
}

function reportCursor() {
  if (!view) return;
  const head = view.state.selection.main.head;
  const line = view.state.doc.lineAt(head);
  post({
    type: "cursor",
    path: currentPath,
    line: line.number,
    column: head - line.from + 1,
    selection: view.state.selection.ranges.reduce((total, range) => total + (range.to - range.from), 0),
  });
}

// ---------------------------------------------------------------------------
// Commands from Swift

function applySettings(next) {
  settings = { ...settings, ...next };
  if (!view) return;
  view.dispatch({
    effects: [
      gutterConf.reconfigure(settings.lineNumbers ? [lineNumbers(), highlightActiveLineGutter(), foldGutter()] : []),
      wrapConf.reconfigure(settings.wordWrap ? EditorView.lineWrapping : []),
      tabConf.reconfigure(tabExtension()),
      activeLineConf.reconfigure(settings.highlightActiveLine ? highlightActiveLine() : []),
      specialCharsConf.reconfigure(settings.showInvisibles ? highlightSpecialChars() : []),
      fontConf.reconfigure(fontSizeTheme()),
    ],
  });
}

let currentLanguage = "plaintext";
let currentTheme = "dark";

function applyTheme(mode) {
  currentTheme = mode === "light" ? "light" : "dark";
  if (!view) return;
  view.dispatch({
    effects: [
      themeConf.reconfigure(currentTheme === "light" ? lightTheme : darkTheme),
      highlightConf.reconfigure(syntaxHighlighting(currentTheme === "light" ? lightHighlight : darkHighlight)),
    ],
  });
}

function openFile(payload) {
  const { path, content, language, readOnly } = payload;
  currentPath = path || "";
  currentLanguage = language || "plaintext";
  suppressChange = true;
  const state = createState(content || "", currentLanguage, !!readOnly);
  if (view) {
    view.setState(state);
  } else {
    view = new EditorView({ state, parent: document.getElementById("editor") });
  }
  suppressChange = false;
  applyTheme(currentTheme);
  view.requestMeasure();
  view.focus();
  post({ type: "opened", path: currentPath });
}

function replaceContent(content) {
  if (!view) return;
  const cursor = view.state.selection.main.head;
  suppressChange = true;
  view.dispatch({
    changes: { from: 0, to: view.state.doc.length, insert: content },
    selection: { anchor: Math.min(cursor, content.length) },
  });
  suppressChange = false;
}

function setDiagnosticItems(items) {
  if (!view) return;
  const diagnostics = [];
  for (const item of items || []) {
    try {
      const line = view.state.doc.line(Math.min(Math.max(item.line || 1, 1), view.state.doc.lines));
      const from = Math.min(line.from + Math.max((item.column || 1) - 1, 0), line.to);
      const to = item.endColumn
        ? Math.min(line.from + Math.max(item.endColumn - 1, 1), line.to)
        : Math.min(from + 1, line.to);
      diagnostics.push({
        from,
        to: Math.max(from, to),
        severity: item.severity === "warning" ? "warning" : item.severity === "info" ? "info" : "error",
        message: item.message || "Problem",
      });
    } catch (_) {
      // Ignore out-of-range positions.
    }
  }
  view.dispatch(setDiagnostics(view.state, diagnostics));
}

function goToLine(line) {
  if (!view) return;
  const target = Math.min(Math.max(line, 1), view.state.doc.lines);
  const info = view.state.doc.line(target);
  view.dispatch({
    selection: { anchor: info.from },
    effects: EditorView.scrollIntoView(info.from, { y: "center" }),
  });
  view.focus();
}

function runCommand(name) {
  if (!view) return;
  switch (name) {
    case "undo": undo(view); break;
    case "redo": redo(view); break;
    case "selectAll": selectAll(view); break;
    case "search": openSearchPanel(view); break;
    case "focus": view.focus(); break;
    default: break;
  }
}

window.MobileIDE = {
  receive(json) {
    let message;
    try {
      message = typeof json === "string" ? JSON.parse(json) : json;
    } catch (error) {
      post({ type: "log", message: "Bad command JSON: " + String(error) });
      return;
    }
    switch (message.type) {
      case "open": openFile(message); break;
      case "settings": applySettings(message); break;
      case "theme": applyTheme(message.mode); break;
      case "content": replaceContent(message.content || ""); break;
      case "diagnostics": setDiagnosticItems(message.items); break;
      case "goto": goToLine(message.line || 1); break;
      case "command": runCommand(message.name); break;
      case "reloadSettings":
        applySettings(settings);
        break;
      default:
        post({ type: "log", message: "Unknown command: " + message.type });
    }
  },
  save() {
    flushChange();
    post({ type: "save", path: currentPath });
  },
  getContent() {
    return view ? view.state.doc.toString() : "";
  },
  flush() {
    flushChange();
  },
};

// Intercept Cmd/Ctrl+S, and report when the page is backgrounded so no edits are lost.
window.addEventListener("keydown", (event) => {
  if ((event.metaKey || event.ctrlKey) && event.key.toLowerCase() === "s") {
    event.preventDefault();
    window.MobileIDE.save();
  }
});

document.addEventListener("visibilitychange", () => {
  if (document.hidden) flushChange();
});

window.addEventListener("pagehide", () => flushChange());

// Keep the view sized correctly when the keyboard appears.
if (window.visualViewport) {
  window.visualViewport.addEventListener("resize", () => {
    if (view) view.requestMeasure();
  });
}

post({ type: "ready" });
