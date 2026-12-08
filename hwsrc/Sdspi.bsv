package Sdspi;

import Vector::*;
import ConfigReg::*;
import RegIf::*;
import SdspiRegs::*;

typedef struct {
  Bool crc;
} SdspiCfg;

interface SdspiIfc#(numeric type aw, numeric type dw, numeric type blocks);
  interface RegIf#(aw, dw) regs;
  (* always_ready *) method Bool irq;
endinterface

function Bit#(7) sdCrc7(Bit#(40) cmd);
  Bit#(7) c = 0;
  for (Integer i = 39; i >= 0; i = i - 1) begin
    Bit#(1) fb = c[6] ^ cmd[i];
    c = { c[5:0], 1'b0 } ^ (fb == 1'b1 ? 7'h09 : 7'h0);
  end
  return c;
endfunction

function Bit#(16) sdCrc16Word(Bit#(32) w);
  Bit#(16) c = 0;
  for (Integer i = 31; i >= 0; i = i - 1) begin
    Bit#(1) fb = c[15] ^ w[i];
    c = { c[14:0], 1'b0 } ^ (fb == 1'b1 ? 16'h1021 : 16'h0);
  end
  return c;
endfunction

module mkSdspi#(SdspiCfg cfg)(SdspiIfc#(aw, dw, blocks))
    provisos (Mul#(TDiv#(dw, 8), 8, dw), Add#(_a, 8, aw), Add#(_w0, 32, dw));

  SdspiRegsIfc#(aw, dw) r <- mkSdspiRegs;

  Integer nBlks = valueOf(blocks);
  Vector#(blocks, Reg#(Bit#(32))) cardMem <- replicateM(mkConfigReg(0));
  Reg#(Bit#(3))  initStR <- mkConfigReg(0); // 0=Idle,1=CMD0,2=CMD8,3=ACMD41,4=CMD58/Ready
  Reg#(Bool)     sdhcR   <- mkConfigReg(False);
  Reg#(Bool)     busyR   <- mkConfigReg(False);
  Reg#(Bool)     doneR   <- mkConfigReg(False);
  Reg#(Bit#(32)) rdatR   <- mkConfigReg(0);
  Reg#(Bit#(7))  crc7R   <- mkConfigReg(0);
  Reg#(Bit#(16)) crc16R  <- mkConfigReg(0);

  Reg#(Bool)     cmdP[2] <- mkCReg(2, False);
  Reg#(Bit#(8))  cmdV[2] <- mkCReg(2, 0);

  (* no_implicit_conditions, fire_when_enabled *)
  rule drive_regs;
    Bit#(16) nb16 = fromInteger(nBlks);
    r.arch_id_in(32'h0600_006B);
    r.cap_in({ 15'b0, pack(cfg.crc), nb16 });
    r.version_in(32'h0001_0000);
    r.rdata_in(rdatR);
    r.crc_out_in(cfg.crc ? { 8'b0, crc16R, 1'b0, crc7R } : 0);
    r.sts_in({ 26'b0, pack(doneR), pack(busyR), pack(sdhcR), initStR });
  endrule

  rule step_sd;
    if (busyR && initStR != 3'd4) begin
      if (initStR < 3'd3) begin
        initStR <= initStR + 1;
      end else begin
        initStR <= 3'd4;
        sdhcR   <= True;
        busyR   <= False;
        doneR   <= True;
      end
    end else if (cmdP[0]) begin
      cmdP[0] <= False;
      Bit#(8) c = cmdV[0];
      if (c == 8'h1) begin
        initStR <= 3'd1;
        busyR   <= True;
        doneR   <= False;
        if (cfg.crc) crc7R <= sdCrc7({ 8'h48, 32'h0000_01AA }); // CMD8 CRC7
      end else if (initStR == 3'd4) begin
        if (c == 8'h2) begin
          for (Integer i = 0; i < nBlks; i = i + 1)
            if (r.blk_addr == fromInteger(i)) cardMem[i] <= r.wdata;
          if (cfg.crc) begin
            crc7R  <= sdCrc7({ 8'h58, r.blk_addr });
            crc16R <= sdCrc16Word(r.wdata);
          end
          doneR <= True;
        end else if (c == 8'h3) begin
          Bit#(32) rv = 0;
          for (Integer i = 0; i < nBlks; i = i + 1)
            if (r.blk_addr == fromInteger(i)) rv = cardMem[i];
          rdatR <= rv;
          if (cfg.crc) begin
            crc7R  <= sdCrc7({ 8'h51, r.blk_addr });
            crc16R <= sdCrc16Word(rv);
          end
          doneR <= True;
        end
      end
    end
  endrule

  interface RegIf regs;
    method ActionValue#(RegRsp#(dw)) access(RegReq#(aw, dw) req);
      Bit#(8) a = truncate(req.addr);
      if (req.write && a == 8'h10 && r.ctrl[0] == 1'b1) begin
        Bit#(32) v = truncate(req.wdata);
        if (v[7:0] != 0) begin
          cmdP[1] <= True;
          cmdV[1] <= v[7:0];
        end
      end
      let rsp <- r.regs.access(req);
      return rsp;
    endmethod
  endinterface

  method Bool irq = doneR && (r.ctrl[1] == 1'b1);
endmodule

endpackage
