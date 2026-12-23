// Languages that highlight.js does not have. Small rules of our own, in its format.
hljs.registerLanguage("terraform", hljs => {
  const string = {
    scope: "string", begin: '"', end: '"', illegal: "\\n",
    contains: [hljs.BACKSLASH_ESCAPE, { scope: "subst", begin: /\$\{/, end: /\}/ }],
  };
  return {
    keywords: {
      keyword: "for in if else endif endfor",
      literal: "true false null",
      type: "string number bool list map set object tuple any",
      "variable.language": "var local module data each count self path",
    },
    contains: [
      hljs.HASH_COMMENT_MODE, hljs.C_LINE_COMMENT_MODE, hljs.C_BLOCK_COMMENT_MODE, string,
      { scope: "string", begin: /<<[-~]?([A-Z_]+)\n/, end: /^\s*[A-Z_]+$/ },
      { scope: "keyword", begin: /^(resource|data|variable|output|provider|module|locals|terraform|moved|import|check)(?=\s+["{])/ },
      { scope: "attr", begin: /[\w-]+(?=\s*=[^=>])/ },
      { scope: "title", begin: /^\s+[\w-]+(?=\s+("[^"\n]*"\s*)?\{)/ },
      { scope: "title.function", begin: /\b[a-z]\w*(?=\()/ },
      hljs.C_NUMBER_MODE,
    ],
  };
});
hljs.registerLanguage("zig", hljs => ({
  keywords: {
    keyword: "addrspace align allowzero and anyframe anytype asm async await break callconv catch comptime const continue defer else enum errdefer error export extern fn for if inline linksection noalias noinline nosuspend opaque or orelse packed pub resume return struct suspend switch test threadlocal try union unreachable usingnamespace var volatile while",
    literal: "true false null undefined",
    type: "bool void noreturn type anyerror comptime_int comptime_float usize isize f16 f32 f64 f80 f128",
  },
  contains: [
    hljs.C_LINE_COMMENT_MODE, hljs.QUOTE_STRING_MODE, hljs.APOS_STRING_MODE,
    { scope: "string", begin: /\\\\/, end: /$/ },
    { scope: "built_in", begin: /@[a-zA-Z]\w*/ },
    { scope: "type", begin: /\b[iu]\d+\b/ },
    { begin: [/\bfn/, /\s+/, /\w+/], beginScope: { 1: "keyword", 3: "title.function" } },
    hljs.C_NUMBER_MODE,
  ],
}));
hljs.registerLanguage("gomod", hljs => ({
  keywords: "module go toolchain require replace exclude retract use godebug tool ignore",
  contains: [hljs.C_LINE_COMMENT_MODE, { scope: "number", begin: /\bv\d+\.\d+\.\d+[\w.+-]*|\b\d+\.\d+(\.\d+)?\b/ }, { scope: "string", begin: /[\w-]+\.[\w.-]+\/[\w./~-]+/ }],
}));
hljs.registerLanguage("ignore", hljs => ({
  contains: [{ scope: "comment", begin: /^#/, end: /$/ }, { scope: "keyword", begin: /^!/ }, { scope: "number", begin: /[*?]+|\[[^\]\n]+\]/ }],
}));
hljs.registerLanguage("log", hljs => ({
  contains: [
    { scope: "number", begin: /\b\d{4}[-/]\d\d[-/]\d\d([T ]\d\d:\d\d(:\d\d)?([.,]\d+)?(Z|[+-]\d\d:?\d\d)?)?|\b\d\d:\d\d:\d\d([.,]\d+)?/ },
    { scope: "deletion", begin: /\b(ERROR|FATAL|CRITICAL|PANIC|error|fatal|panic)\b/ },
    { scope: "keyword", begin: /\b(TRACE|DEBUG|INFO|NOTICE|WARN|WARNING|trace|debug|info|notice|warn|warning)\b/ },
    hljs.QUOTE_STRING_MODE,
    { scope: "attr", begin: /\b[\w.]+(?==)/ },
    { scope: "number", begin: /\b\d+(\.\d+)*(ms|s|KB|MB|GB)?\b/ },
  ],
}));
