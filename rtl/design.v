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

// Open-drain, single-controller I2C. Use a peripheral clock at 4x nominal
// SCL. A high drive enable pulls the pin low. Wait for resolved SCL on
// every released clock, including repeated START and STOP.
module i2c_controller #(parameter STRETCH_LIMIT=255)(
    input clk,rst,start,
    input [6:0] address,
    input [7:0] data,reg_addr,
    input use_reg,read_reg,
    input scl_i,sda_i,
    output reg scl_low,sda_low,busy,done,nack,timeout,
    output reg [7:0] read_data
);
    localparam IDLE=0,BEGIN_TX=1,LOW=2,SETUP=3,RAISE=4,SAMPLE=5,
               FALL=6,STOP_LOW=7,STOP_HIGH=8,RELEASE_BUS=9,FINISH=10,
               PREP_RESTART=11,RESTART_HIGH=12,WAIT_HIGH=13;
    localparam ADDR_W=0,INDEX=1,WRITE_DATA=2,ADDR_R=3,READ_DATA=4;
    reg [3:0] state,position;
    reg [2:0] phase;
    reg [7:0] shift,payload,subaddress;
    reg [6:0] target;
    reg indexed,reading;
    reg [31:0] waited;
    wire waiting=(state==SAMPLE || state==WAIT_HIGH || state==RELEASE_BUS) && !scl_i;

    always @(posedge clk) begin
        done <= 0;
        if(rst) begin
            state <= IDLE; busy <= 0; nack <= 0; timeout <= 0; waited <= 0;
            scl_low <= 0; sda_low <= 0;
            position <= 0; shift <= 0; payload <= 0; phase <= ADDR_W;
            reading <= 0; indexed <= 0; target <= 0; subaddress <= 0; read_data <= 0;
        end else if(waiting) begin
            if(waited==STRETCH_LIMIT-1) begin
                // A stuck clock prevents a legal STOP. Release our pins and
                // report the timeout, leaving bus recovery to the host.
                scl_low <= 0; sda_low <= 0; timeout <= 1; state <= FINISH;
            end else waited <= waited+1'b1;
        end else begin
            waited <= 0;
            case(state)
                IDLE: if(start && scl_i && sda_i) begin
                    shift <= {address,1'b0}; payload <= data;
                    target <= address; subaddress <= reg_addr;
                    indexed <= use_reg || read_reg; reading <= read_reg;
                    phase <= ADDR_W; position <= 0; nack <= 0; timeout <= 0;
                    busy <= 1; state <= BEGIN_TX;
                end
                BEGIN_TX: begin sda_low <= 1; state <= LOW; end
                LOW: begin scl_low <= 1; state <= SETUP; end
                SETUP: begin
                    // Release for a target ACK or an entire received byte.
                    // The high ninth bit after a read is the controller NACK.
                    sda_low <= (position==8 || phase==READ_DATA) ? 1'b0 : !shift[7];
                    state <= RAISE;
                end
                RAISE: begin scl_low <= 0; state <= SAMPLE; end
                SAMPLE: begin
                    if(position==8 && phase!=READ_DATA) nack <= sda_i;
                    if(position!=8 && phase==READ_DATA) shift <= {shift[6:0],sda_i};
                    state <= FALL;
                end
                FALL: begin
                    scl_low <= 1;
                    if(position!=8) begin
                        if(phase!=READ_DATA) shift <= {shift[6:0],1'b0};
                        position <= position+1'b1; state <= SETUP;
                    end else begin
                        position <= 0;
                        if(nack) state <= STOP_LOW;
                        else case(phase)
                            ADDR_W: begin
                                phase <= indexed ? INDEX : WRITE_DATA;
                                shift <= indexed ? subaddress : payload;
                                state <= SETUP;
                            end
                            INDEX: if(reading) state <= PREP_RESTART;
                                   else begin phase <= WRITE_DATA; shift <= payload; state <= SETUP; end
                            ADDR_R: begin phase <= READ_DATA; shift <= 0; state <= SETUP; end
                            READ_DATA: begin read_data <= shift; state <= STOP_LOW; end
                            default: state <= STOP_LOW;
                        endcase
                    end
                end
                PREP_RESTART: begin sda_low <= 0; state <= RESTART_HIGH; end
                RESTART_HIGH: begin scl_low <= 0; state <= WAIT_HIGH; end
                WAIT_HIGH: begin
                    shift <= {target,1'b1}; phase <= ADDR_R;
                    state <= BEGIN_TX;
                end
                STOP_LOW: begin sda_low <= 1; state <= STOP_HIGH; end
                STOP_HIGH: begin scl_low <= 0; state <= RELEASE_BUS; end
                RELEASE_BUS: begin sda_low <= 0; state <= FINISH; end
                FINISH: begin done <= 1; busy <= 0; state <= IDLE; end
                default: begin state <= IDLE; scl_low <= 0; sda_low <= 0; busy <= 0; end
            endcase
        end
    end
endmodule

// Original single-byte interfaces remain available for existing designs.
module i2c_writer(input clk,rst,start,input [6:0] address,input [7:0] data,
                  input scl_i,sda_i,output scl_low,sda_low,busy,done,nack);
    wire failed,expired;
    wire [7:0] unused_read;
    assign nack=failed || expired;
    i2c_controller ctrl(clk,rst,start,address,data,8'b0,1'b0,1'b0,scl_i,sda_i,
                        scl_low,sda_low,busy,done,failed,expired,unused_read);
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

// Verification top with the SPI pair and complete register interface.
module serial_bus_ext(input clk,rst,spi_start,i2c_start,
    input [7:0] master_tx,slave_tx,payload,input [6:0] address,
    input scl_i,sda_i,output scl_low,sda_low,busy,done,nack,
    output cs_n,sclk,mosi,miso,master_done,slave_done,
    output [7:0] master_rx,slave_rx,
    input [7:0] reg_addr,input use_reg,read_reg,output timeout,output [7:0] read_data);
    spi_master m(clk,rst,spi_start,master_tx,miso,cs_n,sclk,mosi,master_rx,master_done);
    spi_slave s(clk,rst,cs_n,sclk,mosi,slave_tx,miso,slave_rx,slave_done);
    i2c_controller ctrl(clk,rst,i2c_start,address,payload,reg_addr,use_reg,read_reg,
                        scl_i,sda_i,scl_low,sda_low,busy,done,nack,timeout,read_data);
endmodule
