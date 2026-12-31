#
#   aviary_header.py
#
#   Generates bp_aviary.h (black-parrot-sdk/libperch) from bp_proc_param_s
#
#   The parameter ROM in bp_nonsynth_host holds bp_proc_param_s, one 32-bit
#   word per field in declaration order, so software finds field i at byte
#   offset 4*i. bp_aviary.h gives each field a PARAM_<NAME> address.
#
#   aviary_header.py -o bp_aviary.h       writes the header
#   aviary_header.py --check bp_aviary.h  exits with 1 if it is out of date
#

import argparse
import os
import re
import sys

default_svh = os.path.join(os.path.dirname(os.path.abspath(__file__)),
                           "..", "..", "src", "include", "bp_common_aviary_cfg_pkgdef.svh")

rom_base_addr = 0x120000

preamble = """\
#ifndef AVIARY_H
#define AVIARY_H

//
// Generated from bp_proc_param_s in black-parrot/bp_common/src/include/bp_common_aviary_cfg_pkgdef.svh
//   by black-parrot/bp_common/software/py/aviary_header.py. Do not edit; regenerate it instead.
// It defines a software interface to the hardware parameters available in a BP processor.
//   Currently this is implemented as a non-synth ROM in a host module, but on a real BP chip
//   this file could be in flash, some static bootrom, etc. For this reason, we don't
//   optimize for size.
//

#define PARAM_ROM_BASE_ADDR 0x%x

"""

def struct_fields(svh_text):
  """Returns the field names of bp_proc_param_s, in declaration order."""
  m = re.search(r"typedef\s+struct\s+packed\s*\{(.*?)\}\s*bp_proc_param_s\s*;", svh_text, re.S)
  if not m:
    raise ValueError("bp_proc_param_s not found")
  body = re.sub(r"//[^\n]*", "", m.group(1))
  fields = []
  for decl in body.split(";"):
    decl = " ".join(decl.split())
    if not decl:
      continue
    fm = re.fullmatch(r"int\s+(\w+)", decl)
    if not fm:
      # Every field must be a 32-bit int, or the offsets below are wrong
      raise ValueError("field is not a plain int: '%s'" % decl)
    fields.append(fm.group(1))
  return fields

def header(fields):
  lines = [preamble % rom_base_addr]
  for i, f in enumerate(fields):
    name = "PARAM_" + f.upper()
    lines.append("#define %-42s((char *)(PARAM_ROM_BASE_ADDR | 0x%04x))\n" % (name, 4*i))
  lines.append("\n#endif\n\n")
  return "".join(lines)

def run_self_tests():
  import unittest

  class AviaryHeaderTest(unittest.TestCase):
    def test_offsets_follow_declaration_order(self):
      text = header(struct_fields("typedef struct packed\n{\n  int a_b;\n  // c\n  int cc;\n} bp_proc_param_s;"))
      defines = [l.split() for l in text.splitlines() if l.startswith("#define PARAM_") and "|" in l]
      self.assertEqual([(d[1], d[-1]) for d in defines], [("PARAM_A_B", "0x0000))"), ("PARAM_CC", "0x0004))")])

    def test_rejects_fields_that_are_not_int(self):
      with self.assertRaises(ValueError):
        struct_fields("typedef struct packed { int a; logic [7:0] b; } bp_proc_param_s;")

    def test_reads_the_real_struct(self):
      with open(default_svh) as f:
        fields = struct_fields(f.read())
      self.assertEqual(fields[0], "cc_x_dim")
      self.assertEqual(len(fields), len(set(fields)))

  suite = unittest.defaultTestLoader.loadTestsFromTestCase(AviaryHeaderTest)
  result = unittest.TextTestRunner(verbosity=2).run(suite)
  return 0 if result.wasSuccessful() else 1

if __name__ == "__main__":
  parser = argparse.ArgumentParser(description="Generates bp_aviary.h from bp_proc_param_s")
  parser.add_argument("--self-test", action="store_true", help="run regression tests and exit")
  parser.add_argument("--svh", default=default_svh, help="file that defines bp_proc_param_s")
  group = parser.add_mutually_exclusive_group()
  group.add_argument("-o", "--output", help="file to write (default: stdout)")
  group.add_argument("--check", metavar="bp_aviary.h", help="exit with 1 if this file is out of date")
  args = parser.parse_args()

  if args.self_test:
    sys.exit(run_self_tests())

  with open(args.svh) as f:
    try:
      text = header(struct_fields(f.read()))
    except ValueError as e:
      sys.exit("%s: %s" % (args.svh, e))

  if args.check:
    with open(args.check) as f:
      if f.read() != text:
        sys.exit("%s is out of date: regenerate it with %s" % (args.check, os.path.basename(sys.argv[0])))
  elif args.output:
    with open(args.output, "w") as f:
      f.write(text)
  else:
    sys.stdout.write(text)
