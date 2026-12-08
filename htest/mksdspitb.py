"""SDSPI behavioral testbench: CMD0/8/41/58 init FSM, CRC-7/CRC-16, CMD24 write and CMD17 read."""
import json
import pathlib
import sys

out = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else ".").resolve()
out.mkdir(parents=True, exist_ok=True)
cfg = json.loads(sys.argv[2]) if len(sys.argv) > 2 else {}
label = cfg.get("label", "")
k = cfg.get("knobs") or {}
blocks = int(k.get("blocks", 8))
crc = bool(k.get("crc", True))

(out / f"Sdspi{label}Tb.bsv").write_text(f'''package Sdspi{label}Tb;

import ConfigReg::*;
import RegIf::*;
import Sdspi::*;

(* synthesize *)
module mkSdspi{label}Tb(Empty);
  SdspiIfc#(8, 32, {blocks}) dut <- mkSdspi(SdspiCfg {{ crc: {str(crc).title()} }});
  Reg#(Bit#(8)) step <- mkConfigReg(0);
  Reg#(Bool) bad <- mkReg(False);
  Reg#(Bool) irqObs <- mkConfigReg(False);

  rule obs_irq;
    irqObs <= dut.irq;
  endrule

  rule run;
    Bool failNow = False;
    case (step)
      0: noAction;
      1: begin
        let _ <- dut.regs.access(RegReq {{ addr: 8'h00, write: True, wdata: 32'h3, wstrb: 4'hF }});
      end
      2: begin
        let _ <- dut.regs.access(RegReq {{ addr: 8'h10, write: True, wdata: 32'h1, wstrb: 4'hF }}); // init FSM
      end
      9: begin
        let st <- dut.regs.access(RegReq {{ addr: 8'h1C, write: False, wdata: 0, wstrb: 4'hF }});
        if (!irqObs || st.rdata[3:0] != 4'b1100) begin
          $display("FAIL init st=%08h irq=%b", st.rdata, irqObs);
          failNow = True;
        end
      end
      10: begin
        let _ <- dut.regs.access(RegReq {{ addr: 8'h04, write: True, wdata: 32'd2, wstrb: 4'hF }});
      end
      11: begin
        let _ <- dut.regs.access(RegReq {{ addr: 8'h0C, write: True, wdata: 32'h5344_3234, wstrb: 4'hF }});
      end
      12: begin
        let _ <- dut.regs.access(RegReq {{ addr: 8'h10, write: True, wdata: 32'h2, wstrb: 4'hF }}); // CMD24
      end
      14: begin
        let _ <- dut.regs.access(RegReq {{ addr: 8'h10, write: True, wdata: 32'h3, wstrb: 4'hF }}); // CMD17
      end
      16: begin
        let rd <- dut.regs.access(RegReq {{ addr: 8'h14, write: False, wdata: 0, wstrb: 4'hF }});
        let cr <- dut.regs.access(RegReq {{ addr: 8'h18, write: False, wdata: 0, wstrb: 4'hF }});
        if (rd.rdata != 32'h5344_3234 || ({str(crc).title()} && cr.rdata == 0)) begin
          $display("FAIL blk rd=%08h crc=%08h", rd.rdata, cr.rdata);
          failNow = True;
        end
      end
      default: if (step >= 18) begin
        if (bad || failNow) $finish(1);
        else begin $display("PASS SdspiTb"); $finish(0); end
      end
    endcase
    if (failNow) bad <= True;
    step <= step + 1;
  endrule
endmodule

endpackage
''', encoding="utf-8")
