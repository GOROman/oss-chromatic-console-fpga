/*  This file is part of JT51.

    JT51 is free software: you can redistribute it and/or modify
    it under the terms of the GNU General Public License as published by
    the Free Software Foundation, either version 3 of the License, or
    (at your option) any later version.

    JT51 is distributed in the hope that it will be useful,
    but WITHOUT ANY WARRANTY; without even the implied warranty of
    MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
    GNU General Public License for more details.

    You should have received a copy of the GNU General Public License
    along with JT51.  If not, see <http://www.gnu.org/licenses/>.
    
    Author: Jose Tejada Gomez. Twitter: @topapate
    Version: 1.0
    Date: 27-10-2016
    */

// The rst scheme makes this module synthesizable as LUT shift register. This
// saves 18% of logic cells at JT51 top level (3347 vs 2747)
// for the reset value to be applied, the reset must be enabled for as many
// clock cycles as stages are in the shift register
module jt51_sh #(
    parameter width=5,
    parameter stages=32,
    parameter rstval=1'b0,
    parameter use_bram=1
) (
    input                           rst,
    input                           clk,
    input                           cen,
    input       [width-1:0]         din,
    output      [width-1:0]         drop
);

genvar i;
generate
    if (use_bram) begin: bram_shift
        reg [(width*stages)-1:0] bits
            /* synthesis syn_srlstyle="block_ram" syn_ramstyle="block_ram" */;
        for (i=0; i < width; i=i+1) begin: bit_shifter
            always @(posedge clk) if(cen) begin
                bits[(i*stages) +: stages] <=
                    {bits[(i*stages) +: stages-1], din[i]};
            end
            assign drop[i] = rst ? rstval[0] : bits[(i+1)*stages-1];
        end
    end else begin: register_shift
        reg [(width*stages)-1:0] bits
            /* synthesis syn_srlstyle="registers" syn_ramstyle="registers" */;
        for (i=0; i < width; i=i+1) begin: bit_shifter
            always @(posedge clk) if(cen) begin
                bits[(i*stages) +: stages] <=
                    {bits[(i*stages) +: stages-1], din[i]};
            end
            assign drop[i] = rst ? rstval[0] : bits[(i+1)*stages-1];
        end
    end
endgenerate

endmodule
