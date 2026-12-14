# The gate is judged by its own project; internal networks pass

Card 739, ruled by the advisor and pv. The shared compose policy refused every app's gate compose file. Two parts of that are changed here; the third, external volumes, has its own decision, `gate-cache-volume-allowlist`.

A network may set `internal`, in deploys and gates alike. An internal network only takes access away (its containers get no route out), so it cannot widen what root's compose runs. Only a true or false is accepted: any other value is refused by its own rule, so a value compose might read differently than the policy does never reaches compose.

The gate renders the config it judges with `-p <gate project>` (`<app>-gate-<hex>`) and passes that project to the policy as the app, instead of the app's own name. The policy then holds the top-level name, every volume name and every network name to the gate's project, which is the line that keeps the gate's `down -v` away from production's volumes. The gate's own second check of those names is deleted, so the line lives in one place, the policy, and its deletion mutant targets the policy's rule. The policy judges the config compose resolved, never the raw YAML: files use `!override` and `!reset`, and `${VAR}` names resolve only there. An app keeps its own `name:` key, because `-p` overrides it in the resolved config; a file judged without `-p` carries its static name, which is not the project, and is refused. Nothing else in the policy keys on the app name: the extra-binds list is read by the tree's directory name, and the gate points it at an empty directory.

The resolved config can carry secret values. It goes from compose into a shell variable and from there only through pipes into jq and python; it is never printed, logged or written to a file, and no test prints it.

External volumes stay refused in deploys. In a gate, root's per-app list may open one: decision `gate-cache-volume-allowlist`.
