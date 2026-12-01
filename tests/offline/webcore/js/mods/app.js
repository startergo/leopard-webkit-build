import React, { version } from "react";
import { createRoot } from "react-dom/client";
import { c } from "react/compiler-runtime";
window.__gh = [React.name, version, createRoot(), c].join(",");
