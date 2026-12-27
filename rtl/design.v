`timescale 1ns/1ps

// SPI mode 0. One byte per active-low select, MSB first.
module spi_master(input clk,rst,start,input [7:0] data,input miso,
                  output reg cs_n,sclk,output mosi,output reg [7:0] received,output reg done);
    reg [7:0] tx,rx;
    reg [2:0] bit_no;
    reg [1:0] divider;
    assign mosi=tx[7];
    always @(posedge clk) begin
        done <= 0;
        if(rst) begin
            cs_n <= 1; sclk <= 0; tx <= 0; received <= 0;
            rx <= 0; bit_no <= 0; divider <= 0;
        end else if(cs_n) begin
            if(start) begin
                cs_n <= 0; tx <= data; bit_no <= 0; divider <= 0;
            end
        end else begin
            divider <= divider+1'b1;
            if(divider==3) begin
                sclk <= !sclk;
                if(!sclk) rx <= {rx[6:0],miso};
                else begin
                    tx <= {tx[6:0],1'b0};
                    bit_no <= bit_no+1'b1;
                    if(bit_no==7) begin
                        cs_n <= 1; received <= rx; done <= 1;
                    end
                end
            end
        end
    end
endmodule

// Samples a synchronous mode-0 interface with a faster system clock.
module spi_slave(input clk,rst,cs_n,sclk,mosi,input [7:0] data,
                 output miso,output reg [7:0] received,output reg done);
    reg last;
    reg [7:0] tx,rx;
    reg [2:0] bits;
    assign miso=tx[7];
    always @(posedge clk) begin
        last <= sclk;
        done <= 0;
        if(rst || cs_n) begin
            tx <= data; bits <= 0; rx <= 0;
            if(rst) received <= 0;
        end else if(sclk && !last) begin
            rx <= {rx[6:0],mosi};
            bits <= bits+1'b1;
            if(bits==7) begin
                received <= {rx[6:0],mosi}; done <= 1;
            end
        end else if(!sclk && last) tx <= {tx[6:0],1'b0};
    end
endmodule

// One write transaction. Drive-low enables model an open-drain pad.
// Every released clock waits for a high level on the resolved bus.
module i2c_writer(input clk,rst,start,input [6:0] address,input [7:0] data,
                  input scl_i,sda_i,output reg scl_low,sda_low,
                  output reg busy,done,nack);
    localparam IDLE=0,BEGIN_TX=1,LOW=2,SETUP=3,RAISE=4,SAMPLE=5,
               FALL=6,STOP_LOW=7,STOP_HIGH=8,RELEASE_BUS=9,FINISH=10;
    reg [3:0] state,position;
    reg [7:0] shift,payload;
    reg second;
    always @(posedge clk) begin
        done <= 0;
        if(rst) begin
            state <= IDLE; busy <= 0; nack <= 0;
            scl_low <= 0; sda_low <= 0;
            position <= 0; shift <= 0; payload <= 0; second <= 0;
        end else case(state)
            IDLE: if(start && scl_i && sda_i) begin
                shift <= {address,1'b0}; payload <= data;
                second <= 0; position <= 0; nack <= 0;
                busy <= 1; state <= BEGIN_TX;
            end
            BEGIN_TX: begin sda_low <= 1; state <= LOW; end
            LOW: begin scl_low <= 1; state <= SETUP; end
            SETUP: begin
                sda_low <= (position==8) ? 1'b0 : !shift[7];
                state <= RAISE;
            end
            RAISE: begin scl_low <= 0; state <= SAMPLE; end
            SAMPLE: if(scl_i) begin
                if(position==8) nack <= sda_i;
                state <= FALL;
            end
            FALL: begin
                scl_low <= 1;
                if(position==8) begin
                    if(second || nack) state <= STOP_LOW;
                    else begin
                        shift <= payload; position <= 0; second <= 1; state <= SETUP;
                    end
                end else begin
                    shift <= {shift[6:0],1'b0};
                    position <= position+1'b1; state <= SETUP;
                end
            end
            STOP_LOW: begin sda_low <= 1; state <= STOP_HIGH; end
            STOP_HIGH: begin scl_low <= 0; state <= RELEASE_BUS; end
            RELEASE_BUS: if(scl_i) begin sda_low <= 0; state <= FINISH; end
            FINISH: begin done <= 1; busy <= 0; state <= IDLE; end
            default: begin state <= IDLE; scl_low <= 0; sda_low <= 0; busy <= 0; end
        endcase
    end
endmodule

module serial_bus(input clk,rst,spi_start,i2c_start,
    input [7:0] master_tx,slave_tx,payload,input [6:0] address,
    input scl_i,sda_i,output scl_low,sda_low,busy,done,nack,
    output cs_n,sclk,mosi,miso,master_done,slave_done,
    output [7:0] master_rx,slave_rx);
    spi_master m(clk,rst,spi_start,master_tx,miso,cs_n,sclk,mosi,master_rx,master_done);
    spi_slave s(clk,rst,cs_n,sclk,mosi,slave_tx,miso,slave_rx,slave_done);
    i2c_writer w(clk,rst,i2c_start,address,payload,scl_i,sda_i,scl_low,sda_low,busy,done,nack);
endmodule
