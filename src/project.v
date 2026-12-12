/*
 * Copyright (c) 2026 Rishan Chakraborty
 * SPDX-License-Identifier: Apache-2.0
 */
`default_nettype none

module tt_um_qick_sequencer (
    input  wire [7:0] ui_in,    // Dedicated inputs
    output wire [7:0] uo_out,   // Dedicated outputs
    input  wire [7:0] uio_in,   // IOs: Input path
    output wire [7:0] uio_out,  // IOs: Output path
    output wire [7:0] uio_oe,   // IOs: Enable path (0=input, 1=output)
    input  wire       ena,      // Always 1 when powered
    input  wire       clk,      // 50 MHz system clock
    input  wire       rst_n     // Active-low synchronous reset
);

    wire [3:0] dac_out;
    wire       pulse_active;
    wire       run_en;
    wire [1:0] fsm_state;

    qick_sequencer_core u_core (
        .clk          (clk),
        .rst_n        (rst_n),
        .spi_sck      (ui_in[0]),
        .spi_mosi     (ui_in[1]),
        .spi_cs_n     (ui_in[2]),
        .qubit_state  (ui_in[3]),
        .dac_out      (dac_out),
        .pulse_active (pulse_active),
        .run_en       (run_en),
        .fsm_state    (fsm_state)
    );

    assign uo_out  = {fsm_state, run_en, pulse_active, dac_out};
    assign uio_out = 8'b0;
    assign uio_oe  = 8'b0;

    wire _unused = &{ena, ui_in[7:4], uio_in, 1'b0};

endmodule

module qick_sequencer_core (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       spi_sck,
    input  wire       spi_mosi,
    input  wire       spi_cs_n,
    input  wire       qubit_state,
    output reg  [3:0] dac_out,
    output reg        pulse_active,
    output reg        run_en,
    output wire [1:0] fsm_state
);

    // =========================================================================
    // 1. CLOCK DOMAIN CROSSING (2-FF / 3-FF Synchronizers)
    // =========================================================================
    reg [2:0] sck_sync;
    reg [1:0] mosi_sync;
    reg [1:0] cs_sync;
    reg [1:0] q_sync;

    always @(posedge clk) begin
        if (!rst_n) begin
            sck_sync  <= 3'b000;
            mosi_sync <= 2'b00;
            cs_sync   <= 2'b11;
            q_sync    <= 2'b00;
        end else begin
            sck_sync  <= {sck_sync[1:0], spi_sck};
            mosi_sync <= {mosi_sync[0], spi_mosi};
            cs_sync   <= {cs_sync[0], spi_cs_n};
            q_sync    <= {q_sync[0], qubit_state};
        end
    end

    wire sck_rising = (sck_sync[2:1] == 2'b01);
    wire cs_active  = (cs_sync[1] == 1'b0);
    wire q_state_s  = q_sync[1];

    // =========================================================================
    // 2. SPI SLAVE LOADER (Receives 16-bit instructions)
    // =========================================================================
    reg [15:0] spi_shift;
    reg [3:0]  bit_cnt;
    reg [15:0] imem [0:15];
    reg [3:0]  wr_ptr;
    reg        start_stb;
    integer    i;

    always @(posedge clk) begin
        if (!rst_n) begin
            spi_shift <= 16'd0;
            bit_cnt   <= 4'd0;
            wr_ptr    <= 4'd0;
            run_en    <= 1'b0;
            start_stb <= 1'b0;
            for (i = 0; i < 16; i = i + 1) begin
                imem[i] <= 16'd0;
            end
        end else begin
            start_stb <= 1'b0;
            if (!cs_active) begin
                bit_cnt <= 4'd0;
            end else if (sck_rising) begin
                spi_shift <= {spi_shift[14:0], mosi_sync[1]};
                if (bit_cnt == 4'd15) begin
                    bit_cnt <= 4'd0;
                    if ({spi_shift[14:0], mosi_sync[1]} == 16'hE000) begin
                        wr_ptr <= 4'd0;
                        run_en <= 1'b0;
                    end else if ({spi_shift[14:0], mosi_sync[1]} == 16'hF000) begin
                        run_en    <= 1'b1;
                        start_stb <= 1'b1;
                    end else begin
                        imem[wr_ptr] <= {spi_shift[14:0], mosi_sync[1]};
                        wr_ptr       <= wr_ptr + 4'd1;
                    end
                end else begin
                    bit_cnt <= bit_cnt + 4'd1;
                end
            end
        end
    end

    // =========================================================================
    // 3. 16-SAMPLE GAUSSIAN ENVELOPE LUT (4-bit amplitude)
    // =========================================================================
    reg [3:0] env_idx;
    reg [3:0] gauss_val;

    always @(*) begin
        case (env_idx)
            4'd0:    gauss_val = 4'd1;
            4'd1:    gauss_val = 4'd2;
            4'd2:    gauss_val = 4'd4;
            4'd3:    gauss_val = 4'd7;
            4'd4:    gauss_val = 4'd10;
            4'd5:    gauss_val = 4'd13;
            4'd6:    gauss_val = 4'd15;
            4'd7:    gauss_val = 4'd15;
            4'd8:    gauss_val = 4'd15;
            4'd9:    gauss_val = 4'd15;
            4'd10:   gauss_val = 4'd13;
            4'd11:   gauss_val = 4'd10;
            4'd12:   gauss_val = 4'd7;
            4'd13:   gauss_val = 4'd4;
            4'd14:   gauss_val = 4'd2;
            4'd15:   gauss_val = 4'd1;
            default: gauss_val = 4'd0;
        endcase
    end

    // =========================================================================
    // 4. DETERMINISTIC PULSE SEQUENCER FSM
    // =========================================================================
    localparam S_IDLE = 2'd0, S_FETCH = 2'd1, S_WAIT = 2'd2, S_PLAY = 2'd3;

    reg [1:0]  state;
    reg [3:0]  pc;
    reg [13:0] wait_cnt;
    reg [9:0]  loop_cnt;
    reg        loop_init;

    wire [15:0] instr  = imem[pc];
    wire [1:0]  opcode = instr[15:14];
    wire [13:0] arg    = instr[13:0];

    assign fsm_state = state;

    always @(posedge clk) begin
        if (!rst_n) begin
            state        <= S_IDLE;
            pc           <= 4'd0;
            wait_cnt     <= 14'd0;
            loop_cnt     <= 10'd0;
            loop_init    <= 1'b0;
            env_idx      <= 4'd0;
            pulse_active <= 1'b0;
            dac_out      <= 4'd0;
        end else if (!run_en) begin
            state        <= S_IDLE;
            pc           <= 4'd0;
            env_idx      <= 4'd0;
            pulse_active <= 1'b0;
            dac_out      <= 4'd0;
            loop_init    <= 1'b0;
        end else if (start_stb) begin
            state        <= S_FETCH;
            pc           <= 4'd0;
            env_idx      <= 4'd0;
            pulse_active <= 1'b0;
            dac_out      <= 4'd0;
            loop_init    <= 1'b0;
        end else begin
            case (state)
                S_IDLE: begin
                    env_idx      <= 4'd0;
                    pulse_active <= 1'b0;
                    dac_out      <= 4'd0;
                end

                S_FETCH: begin
                    env_idx      <= 4'd0;
                    pulse_active <= 1'b0;
                    dac_out      <= 4'd0;
                    case (opcode)
                        2'b00: begin
                            if (arg == 14'd0) begin
                                state <= S_IDLE;
                            end else begin
                                wait_cnt <= arg - 14'd1;
                                state    <= S_WAIT;
                            end
                        end
                        2'b01: begin
                            env_idx      <= 4'd1;
                            pulse_active <= 1'b1;
                            dac_out      <= gauss_val;
                            state        <= S_PLAY;
                        end
                        2'b10: begin
                            if (!loop_init) begin
                                loop_cnt  <= arg[13:4];
                                loop_init <= 1'b1;
                                pc        <= arg[3:0];
                            end else if (loop_cnt > 10'd1) begin
                                loop_cnt  <= loop_cnt - 10'd1;
                                pc        <= arg[3:0];
                            end else begin
                                loop_init <= 1'b0;
                                pc        <= pc + 4'd1;
                            end
                        end
                        2'b11: begin
                            if (q_state_s) begin
                                env_idx      <= 4'd1;
                                pulse_active <= 1'b1;
                                dac_out      <= gauss_val;
                                state        <= S_PLAY;
                            end else begin
                                pc <= pc + 4'd1;
                            end
                        end
                        default: state <= S_IDLE;
                    endcase
                end

                S_WAIT: begin
                    if (wait_cnt == 14'd0) begin
                        pc    <= pc + 4'd1;
                        state <= S_FETCH;
                    end else begin
                        wait_cnt <= wait_cnt - 14'd1;
                    end
                end

                S_PLAY: begin
                    pulse_active <= 1'b1;
                    dac_out      <= gauss_val;
                    if (env_idx == 4'd15) begin
                        env_idx <= 4'd0;
                        pc      <= pc + 4'd1;
                        state   <= S_FETCH;
                    end else begin
                        env_idx <= env_idx + 4'd1;
                    end
                end

                default: state <= S_IDLE;
            endcase
        end
    end
endmodule
