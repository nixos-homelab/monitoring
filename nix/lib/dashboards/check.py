"""Validates v2 dashboards against the JSON schemas of the Grafana Foundation SDK: the resource against the dashboard
schema, each panel's options and fieldConfig.defaults.custom and each query against the schema of its plugin where the
SDK has one. Prints each violation with the dashboard file and its path in it, and exits 1 if there is any.

Usage: check.py SCHEMAS DASHBOARD..., SCHEMAS the SDK's jsonschema directory.
"""

import json
import os
import sys

from jsonschema import Draft7Validator
from jsonschema.exceptions import best_match
from referencing import Registry, Resource

# Grafana's CUE types these as any (`_`), the SDK's JSON schema as object, so a string or number there fails though
# Grafana takes it. Once the SDK types them as any, the check fails here and the entry goes: compare the definitions of
# dashboardv2.jsonschema.json with apps/dashboard/kinds/v2/dashboard_spec.cue of Grafana
ANY = [
    ("MatcherConfig", ["properties", "options"]),
    ("DynamicConfigValue", ["properties", "value"]),
    ("AnnotationQuerySpec", ["properties", "legacyOptions", "additionalProperties"]),
]

schemas, dashboards = sys.argv[1], sys.argv[2:]
documents = {
    name: json.load(open(os.path.join(schemas, name))) for name in os.listdir(schemas) if name.endswith(".jsonschema.json")
}
for definition, path in ANY:
    parent = documents["dashboardv2.jsonschema.json"]["definitions"][definition]
    for key in path[:-1]:
        parent = parent[key]
    if parent[path[-1]].get("type") != "object":
        sys.exit(f"The SDK no longer types {definition}.{'.'.join(path)} as object: drop it from ANY")
    parent[path[-1]] = {}
registry = Registry().with_resources((name, Resource.from_contents(d)) for name, d in documents.items())


def validator(module, *definitions):
    """The validator of the first of `definitions` that the schema of `module` has"""
    found = documents.get(f"{module}.jsonschema.json", {}).get("definitions", {})
    for definition in definitions:
        if definition in found:
            return Draft7Validator({"$ref": f"{module}.jsonschema.json#/definitions/{definition}"}, registry=registry)
    return None


resource = Draft7Validator(
    {
        "type": "object",
        "required": ["apiVersion", "kind", "metadata", "spec"],
        "additionalProperties": False,
        "properties": {
            "apiVersion": {"$ref": "dashboardv2.jsonschema.json#/definitions/DashboardAPIVersion"},
            "kind": {"$ref": "dashboardv2.jsonschema.json#/definitions/DashboardKind"},
            "metadata": {"type": "object"},
            "spec": {"$ref": "dashboardv2.jsonschema.json#/definitions/Dashboard"},
        },
    },
    registry=registry,
)


def leaves(error):
    """The errors of the branch of a oneOf or anyOf that comes closest, in place of the error on the whole"""
    if not error.context:
        yield error
        return
    branches = {}
    for e in error.context:
        branches.setdefault(e.relative_schema_path[0], []).append(e)
    # A branch for another `kind` is the wrong one, however few its other errors
    fitting = [
        b for b in branches.values() if not any(e.validator == "const" and list(e.relative_path) == ["kind"] for e in b)
    ]
    branch = fitting[0] if len(fitting) == 1 else branches[best_match(error.context).relative_schema_path[0]]
    for e in branch:
        yield from leaves(e)


failed = False


def check(file, v, instance, at):
    global failed
    for error in v.iter_errors(instance):
        for leaf in leaves(error):
            failed = True
            where = "".join(f"[{p}]" if isinstance(p, int) else f".{p}" for p in at + list(leaf.absolute_path))
            print(f"{file}: {where or '.'}: {leaf.message}")


for file in dashboards:
    dashboard = json.load(open(file))
    name = os.path.basename(file)
    check(name, resource, dashboard, [])
    elements = dashboard.get("spec", {}).get("elements", {}) if isinstance(dashboard, dict) else {}
    for key, element in elements.items():
        spec = element.get("spec", {})
        at = ["spec", "elements", key, "spec"]
        viz = spec.get("vizConfig", {}).get("spec", {})
        module = spec.get("vizConfig", {}).get("group", "").replace("-", "")
        options = validator(module, "Options")
        if options and "options" in viz:
            check(name, options, viz["options"], at + ["vizConfig", "spec", "options"])
        custom = validator(module, "FieldConfig")
        defaults = viz.get("fieldConfig", {}).get("defaults", {})
        if custom and "custom" in defaults:
            check(name, custom, defaults["custom"], at + ["vizConfig", "spec", "fieldConfig", "defaults", "custom"])
        for i, query in enumerate(spec.get("data", {}).get("spec", {}).get("queries", [])):
            q = query.get("spec", {}).get("query", {})
            v = validator(q.get("group", ""), "Dataquery", "dataquery")
            if v and q.get("spec") is not None:
                check(name, v, q["spec"], at + ["data", "spec", "queries", i, "spec", "query", "spec"])

sys.exit(1 if failed else 0)
