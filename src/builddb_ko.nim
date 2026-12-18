## Collect module infos from kernel modules in the specified kernel build directory and write them on one file.

# Some modules in Linux kernel can compile only as module, not as builtin.
# Even if you run `make allyesconfig`, some options are set to module.
import std/[cmdline, memfiles, os, osproc, strformat, syncio, tempfiles]

let appName = getAppFilename().extractFilename
if paramCount() != 1:
  quit &"usage: {appName} /path/to/kernel/build/directory"

if findExe("objcopy") == "":
  quit"objcopy in binutils is required but missing"

let targetDir = paramStr(1)

var modulePaths = newSeqOfCap[string](256)
for l in lines(targetDir / "modules.order"):
  if l.len == 0:
    continue
  else:
    modulePaths.add l

let output = syncio.open("skc_modules.module.modinfo", fmWrite)
let modInfoPath = genTempPath(appName, ".modinfo")
for mp in modulePaths:
  let mpSplit = mp.splitFile
  let modname = mpSplit.name
  let modPath = (targetDir / mpSplit.dir / mpSplit.name) & ".ko"

  block:
    var objCopyPrc = startProcess("objcopy", args = ["-O", "binary", "--only-section=.modinfo", modPath, modInfoPath], options = {poUsePath, poParentStreams})

    doAssert waitForExit(objCopyPrc) == 0
    close objCopyPrc

  block:
    var f = memfiles.open(modInfoPath)
    # it seems 'name' field is the same to .ko file name but all '-' are converted to '_'.
    var name = modname
    for slice in f.memSlices('\0', '\0'):
      var nameF = "name="
      if slice.size > nameF.len and cmpMem(slice.data, addr nameF[0], nameF.len) == 0:
        name = cast[ptr UncheckedArray[char]](slice.data).toOpenArray(nameF.len, slice.size - 1).substr
        break
    for slice in f.memSlices('\0', '\0'):
      # write each field in the same way as "modules.builtin.modinfo" so that I can reuse the proc to read it.
      # We cannot simply use '\n' instead of '\0' to separate each fields because there are texts containing '\n'.
      output.write name
      output.write '.'
      doAssert output.writeBuffer(slice.data, slice.size) == slice.size
      output.write '\0'
    output.write name
    output.write '.'
    output.write "skc_file="
    output.write (mpSplit.dir / mpSplit.name)
    output.write '\0'
    close f

removeFile modInfoPath
close output

import config2mod
initConfig2Mod("/usr/src/linux").writeConfig2Mod("skc_config2mod.txt")
