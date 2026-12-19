# Alloy syntax and the field extraction that the generic formats of the contract and the pipeline of the module share
{ lib, logs }:
rec {
  # A string as an Alloy string literal (JSON's escapes are Alloy's)
  str = builtins.toJSON;
  # An attrset as an Alloy object of strings
  obj =
    attrs: "{ ${lib.concatStringsSep ", " (lib.mapAttrsToList (k: v: "${str k} = ${str v}") attrs)} }";
  # The prefix generic formats extract raw field names under, apart from the labels Alloy seeds into the extracted map
  rawPrefix = "f.";
  # Message and level come out of the same table as the rest, but end up as the line and a label
  allFields = logs.fields // {
    message = [
      "msg"
      "message"
      "MESSAGE"
      "Message"
    ];
    level = [
      "level"
      "lvl"
      "severity"
      "Level"
      "LEVEL"
      "loglevel"
      "log.level"
    ];
  };
  # Raw names under rawPrefix, from the line or an extracted value, as logfmt or JSON
  extractStages =
    { kind, source }:
    names:
    if kind == "logfmt" then
      ''
        stage.logfmt {
          ${lib.optionalString (source != null) "source  = ${str source}"}
          mapping = ${obj (lib.listToAttrs (map (r: lib.nameValuePair "${rawPrefix}${r}" r) names))}
        }
      ''
    else
      ''
        stage.json {
          ${lib.optionalString (source != null) "source      = ${str source}"}
          expressions = ${
            obj (lib.listToAttrs (map (r: lib.nameValuePair "${rawPrefix}${r}" (str r)) names))
          }
        }
      '';
}
