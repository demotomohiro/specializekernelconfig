import std/[intsets, os, parseopt, sets, strformat, strutils, syncio, tables]
import builtin_modinfo, mod2config, deviceDir, device_name

type
  Options = object
    excludedModulesPath, configsAsBuiltinPath: string

proc cfnmatch(pattern, string: cstring; flags: cint): cint {.importc: "fnmatch", header: "<fnmatch.h>".}

proc readExcludedModules(path: string): HashSet[string] =
  result = initHashSet[string]()
  if path != "":
    var f = syncio.open(path)
    for l in f.lines:
      let l2 = l.strip
      if l2.len != 0 and l2[0] != '#':
        result.incl l2
    close f

proc readConfigsAsBuiltin(path: string): HashSet[string] =
  readExcludedModules(path)

proc main(options: Options) =
  let modules = readModinfo()
  var excludedModules = readExcludedModules(options.excludedModulesPath)
  let mod2config = loadMod2Config()

  var matchedModules = initIntSet()
  const SysFs = "/sys/devices"
  let deviceDirs = getDeviceDirs(SysFs)
  echo "Following paths are relative to ", SysFs
  for dev in deviceDirs:
    let path = dev.path
    echo path.relativePath(SysFs)
    let modalias = dev.modalias
    if modalias.len == 0:
      echo "  Empty modalias!"
    else:
      echo "  modalias: ", modalias
      if (let name = getDeviceName(path, modalias); name != ""):
        echo "  ", name
      var matched = newSeq[int](0)
      for i, m in modules.pairs:
        for p in m.modAliasPatterns:
          if cfnmatch(cstring p, cstring modalias, 0) == 0:
            matched.add i
            incl matchedModules, i
            break
      if matched.len == 0:
        echo "  No matching modules"
      else:
        echo &"  match {matched.len} modules:"
        for idx in matched:
          template m: untyped {.inject.} = modules[idx]
          echo &"    {m.name}", mod2config.getOrDefault(m.name), if m.name in excludedModules: "(excluded)" else: ""
          withValue m.modFields, "description", descs:
            for d in descs:
              echo "      description: ", d
          withValue m.modFields, "skc_file", files:
            if files.len > 0:
              echo "      source path: ", files[0]
          withValue m.modFields, "file", files:
            if files.len > 0:
              echo "      source path: ", files[0]
          withValue m.modFields, "depends", deps:
            for d in deps:
              if d != "":
                echo "      depends: ", d
          if m.isBuiltInOnly:
            echo "      builtin only"
    let driverPath = path / "driver"
    if driverPath.symlinkExists:
      var drv = driverPath.expandSymlink
      drv = path / drv
      normalizePath drv
      #drv = drv.relativePath(SysFs)
      echo &"  currently used driver: {drv.extractFilename} ({drv})"
      let driverModulePath = drv / "module"
      if driverModulePath.symlinkExists:
        var module = driverModulePath.expandSymlink
        module = drv / module
        normalizePath module
        echo &"  currently used module: {module.extractFilename} ({module})"

  block:
    var f = syncio.open("matched.kernelmodules", fmWrite)
    for i in matchedModules:
      let n = modules[i].name
      if n notin excludedModules:
        write f, n
        write f, '\n'
    close f

  block:
    let configsAsBuiltin = readConfigsAsBuiltin(options.configsAsBuiltinPath)
    var fmod = syncio.open("matched_as_module.kernelconfigs", fmWrite)
    var fbuilt = syncio.open("matched_as_builtin.kernelconfigs", fmWrite)
    for i in matchedModules:
      let n = modules[i].name
      if n notin excludedModules:
        for c in mod2config.getOrDefault(n):
          let isBuiltin = modules[i].isBuiltInOnly or c in configsAsBuiltin
          var f = if isBuiltin: fbuilt else: fmod
          write f, "# " & n & "\n"
          write f, c
          write f, '\n'
    close fbuilt
    close fmod

  block:
    ## A set of modules that provide drivers for specific hardwares
    ## and their modalias patterns doesn't match any of modaliases in
    ## /sys/devices.
    var unmatchedModules = initHashSet[string]()
    for i, m in modules:
      var isHardwareModule = false
      for p in m.modAliasPatterns:
        if p.startsWith("devname:"):
          # it seems all modules which has `.alias=devname:*` are software features.
          isHardwareModule = false
          break
        if {':', '*'} in p:
          isHardwareModule = true
      if (isHardwareModule and i notin matchedModules) or
        m.name in excludedModules:
        incl unmatchedModules, m.name

    let config2mod = loadConfig2Mod()
    var f = syncio.open("unmatched.kernelconfigs", fmWrite)
    for c, ms in config2mod:
      var isAllUnmatched = true
      for m in ms:
        if m notin unmatchedModules:
          isAllUnmatched = false
          break
      if isAllUnmatched:
        write f, c
        write f, '\n'
    close f

var options = Options()
for kind, key, val in getopt():
  case kind
  of cmdLongOption:
    case key
    of "config-excluded-modules":
      options.excludedModulesPath = val
    of "config-as-builtin":
      options.configsAsBuiltinPath = val
    else:
      quit "invalid command line option: " & key
  of cmdArgument:
    quit "invalid command line argument: " & key
  of cmdShortOption:
    quit "invalid command line option: " & key
  of cmdEnd:
    discard

main(options)
