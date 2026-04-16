/**
 * This file is part of SCENIC
 * MIT Licence
 * Copyright (c) 2025-2026, Systems Group, ETH Zurich
 * All rights reserved.
 *
 * Permission is hereby granted, free of charge, to any person obtaining a copy
 * of this software and associated documentation files (the "Software"), to deal
 * in the Software without restriction, including without limitation the rights
 * to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
 * copies of the Software, and to permit persons to whom the Software is
 * furnished to do so, subject to the following conditions:

 * The above copyright notice and this permission notice shall be included in all
 * copies or substantial portions of the Software.

 * THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
 * IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
 * FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
 * AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
 * LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
 * OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
 * SOFTWARE.
 */

import lynxTypes::*;

module host_networking_top (
    input  logic            aclk,
    input  logic            aresetn,

    AXI4L.s                 axi_ctrl,

    AXI4SR.s                axis_host_networking_rx,
    AXI4SR.m                axis_host_networking_tx,

    AXI4SR.m                axis_host_send [1],
    AXI4SR.s                axis_host_recv [1],

    metaIntf.m              sq_wr,

    metaIntf.m              notify
);

// Default size of buffer stride
localparam integer BUFF_STRIDE_DEFAULT = 6144;

// For debugging: Packet length counters at all relevant positions in the data stream
logic [31:0] packet_length_at_reception;
logic [31:0] packet_length_at_release;
logic [31:0] packet_length_in_host_send;

////////////////////////////////////////////////////////////////////////////////
//
// SECTION 1: AXI-CTRL PARSING
//
////////////////////////////////////////////////////////////////////////////////

// ----------------------------------------------------------------------------
// Definition of all the communication interfaces to the control parser
// ----------------------------------------------------------------------------

// Base address of the packet buffers
logic [VADDR_BITS-1:0] host_networking_buff_vaddr;

// Stride of every single buffer in the contiguous ring
logic [15:0] host_networking_buff_stride;
assign host_networking_buff_stride = BUFF_STRIDE_DEFAULT;

// Size of the packet buffer ring
logic [15:0] host_networking_ring_size;

// Head and tail pointers of the packet buffer ring
logic [15:0] host_networking_ring_head;
logic [15:0] host_networking_ring_tail;

// IRQ coalescing packet counter
logic [31:0] host_networking_irq_coalesce;

// Timeout value for time-based IRQ triggering if no packets are being received
logic [31:0] host_networking_irq_timeout;

// Coyote thread ID to be used for the local writes
logic [15:0] host_networking_pid;

// Set from the driver, indicates that the hardware is ready to send/receive packets
logic host_networking_active;

// ----------------------------------------------------------------------------
// Instantiation of the control parser
// ----------------------------------------------------------------------------

host_networking_axi_ctrl_parser inst_axi_ctrl_parser (
    .aclk(aclk),
    .aresetn(aresetn),
    .axi_ctrl(axi_ctrl),
    .host_networking_pid(host_networking_pid),
    .host_networking_buff_addr(host_networking_buff_vaddr),
    .host_networking_buff_stride(host_networking_buff_stride),
    .host_networking_ring_size(host_networking_ring_size),
    .host_networking_ring_tail(host_networking_ring_tail),
    .host_networking_ring_head(host_networking_ring_head),
    .host_networking_irq_coalesce(host_networking_irq_coalesce),
    .host_networking_irq_timeout(host_networking_irq_timeout),
    .host_networking_active(host_networking_active)
);


////////////////////////////////////////////////////////////////////////////////
//
// SECTION 2: Definition of the FIFOs for the data stream and meta tags
//
////////////////////////////////////////////////////////////////////////////////

// ----------------------------------------------------------------------------
// FIFO for the data stream
// ----------------------------------------------------------------------------

// Valid out signal for the data stream
logic data_stream_valid_out;

// Data out signal for the data stream
logic [511:0] data_stream_data_out;

// Keep out signal for the data stream
logic [63:0] data_stream_keep_out;

// Ready in signal for the data stream
logic data_stream_ready_in;

// Last out signal for the data stream
logic data_stream_last_out;

// Additional ready signal to be able to tie connection to successful control setup
logic data_stream_fifo_reception_ready;
logic data_stream_fifo_reception_valid;

// Instantiation of the FIFO for the data stream
axis_data_fifo_512_dma_cmd inst_axis_data_fifo_512_dma_cmd(
    .s_axis_aresetn(aresetn),
    .s_axis_aclk(aclk),

    // Signals in -> From the host networking interface
    .s_axis_tvalid(data_stream_fifo_reception_valid),
    .s_axis_tready(data_stream_fifo_reception_ready),
    .s_axis_tdata(axis_host_networking_rx.tdata),
    .s_axis_tkeep(axis_host_networking_rx.tkeep),
    .s_axis_tlast(axis_host_networking_rx.tlast),

    // Signals out -> Towards the release FSM with the merger of Meta-Tag and Data Stream
    .m_axis_tvalid(data_stream_valid_out),
    .m_axis_tready(data_stream_ready_in),
    .m_axis_tdata(data_stream_data_out),
    .m_axis_tkeep(data_stream_keep_out),
    .m_axis_tlast(data_stream_last_out)
);

// Connect the ready signal of the incoming host networking to the control setup and the FIFO reception
assign axis_host_networking_rx.tready = data_stream_fifo_reception_ready && reception_fsm_ready;
assign data_stream_fifo_reception_valid = axis_host_networking_rx.tvalid && host_networking_active && reception_fsm_ready;  // We can only receive data if the control setup has been done (base address of the packet buffers has been set) and if the reception FSM is ready to receive a new stream

// Implement the packet length counter for this FIFO - we count AXI beats. Reset with tlast.
always_ff @(posedge aclk) begin
    if(!aresetn) begin
        packet_length_at_reception <= 0;
        packet_length_at_release <= 0;
    end else begin
        if(data_stream_fifo_reception_valid && data_stream_fifo_reception_ready) begin
            if(axis_host_networking_rx.tlast) begin
                packet_length_at_reception <= 0;
            end else begin
                packet_length_at_reception <= packet_length_at_reception + 1;
            end
        end

        if(data_stream_valid_out && data_stream_ready_in) begin
            if(data_stream_last_out) begin
                packet_length_at_release <= 0;
            end else begin
                packet_length_at_release <= packet_length_at_release + 1;
            end
        end
    end
end


// ----------------------------------------------------------------------------
// FIFO for the meta tags
// ----------------------------------------------------------------------------

// Definition of a meta tag structure in 32 bit to fit within a 32 bit wide FIFO
typedef struct packed {
    logic possession_flag;       // 1 bit -> Indicates whether the buffer is in possession of the FPGA (1) or the Host (0)
    logic [27:0] packet_len;     // 28 bits -> Length of the packet received and allocated in the subsequent buffer
    logic [2:0] rsvd;            // 3 bits -> Reserved for future use
} meta_tag_t;

// Valid in signal for the meta tag stream
logic meta_tag_valid_in;

// Data in signal for the meta tag stream
meta_tag_t meta_tag_data_in;

// Ready out signal for the meta tag stream
logic meta_tag_ready_out;

// Valid out signal for the meta tag stream
logic meta_tag_valid_out;

// Data out signal for the meta tag stream
meta_tag_t meta_tag_data_out;

// Ready in signal for the meta tag stream
logic meta_tag_ready_in;

// Instantiation of the FIFO for the meta tags
axis_meta_fifo_32 inst_axis_meta_fifo_32(
    .s_axis_aresetn(aresetn),
    .s_axis_aclk(aclk),

    // Signals in -> Generated by the reception FSM of the data stream
    .s_axis_tvalid(meta_tag_valid_in),
    .s_axis_tready(meta_tag_ready_out),
    .s_axis_tdata(meta_tag_data_in),
    .s_axis_tkeep(4'b1111),          // Keep is not used for the meta tags, so we set it to all ones
    .s_axis_tlast(1'b1),             // Last is not used for the

    // Signals out -> Towards the release FSM with the merger of Meta-Tag and Data Stream
    .m_axis_tvalid(meta_tag_valid_out),
    .m_axis_tready(meta_tag_ready_in),
    .m_axis_tdata(meta_tag_data_out),
    .m_axis_tkeep(),                 // Keep is not used for the meta tags, so leave the port empty
    .m_axis_tlast()                  // Last is not used for the meta tags, so leave the port empty
);


////////////////////////////////////////////////////////////////////////////////
//
// SECTION 3: Reception FSM to receive the data stream and generate meta tags
//
////////////////////////////////////////////////////////////////////////////////

// ----------------------------------------------------------------------------
// Definition of the states of the reception FSM
// ----------------------------------------------------------------------------

typedef enum logic [3:0] {
    RECEIVE_IDLE = 0,
    RECEIVE_STREAM_CHUNK = 1,
    SUBMIT_META_TAG_TO_FIFO = 2,
    WAIT_FOR_META_TAG_ACCEPTANCE = 3
} reception_state_t;

// ----------------------------------------------------------------------------
// Definition of the signals used in the reception FSM
// ----------------------------------------------------------------------------

// State variable for the reception FSM
reception_state_t reception_state;

// Signal to indicate that the reception FSM can accept a new data stream chunk
logic reception_fsm_ready;

// ----------------------------------------------------------------------------
// FF-logic for the FSM
// ----------------------------------------------------------------------------

always_ff @(posedge aclk) begin
    if(!aresetn) begin

        // Synchronous reset: Move to idle state, reset all the signals for the meta tag FIFO
        reception_state <= RECEIVE_IDLE;
        meta_tag_valid_in <= 1'b0;
        meta_tag_data_in <= 0;
        reception_fsm_ready <= 1'b1;

    end else begin

        // FSM: Case-conditional for the reception_state
        case(reception_state)

            // Idle state: Wait for a valid data stream to arrive (and successful control setup)
            RECEIVE_IDLE: begin
                // Reset the signal for submission of a meta tag to the FIFO
                meta_tag_valid_in <= 1'b0;

                // We're in IDLE and ready to accept a new data stream
                reception_fsm_ready <= 1'b1;

                // Check for a valid data stream and successful control setup (factored into tready signal)
                if(data_stream_fifo_reception_valid && axis_host_networking_rx.tready) begin

                    // Begin to set up the meta tag
                    meta_tag_data_in.possession_flag <= 1'b1; // FPGA takes possession of the buffer
                    meta_tag_data_in.packet_len <= $countones(axis_host_networking_rx.tkeep);         // Count up based on tkeep of the incoming data stream

                    // Move to the next state based on whether the first data chunk is also the last one
                    if(axis_host_networking_rx.tlast) begin
                        reception_state <= SUBMIT_META_TAG_TO_FIFO;

                        // We're no longer ready to accept a new data stream
                        reception_fsm_ready <= 1'b0;
                    end else begin
                        reception_state <= RECEIVE_STREAM_CHUNK;
                    end
                end
            end

            // State to receive subsequent chunks of the data stream until the last chunk is received
            RECEIVE_STREAM_CHUNK: begin
                // Check for a valid data stream
                if(axis_host_networking_rx.tvalid && axis_host_networking_rx.tready) begin

                    // Increment the packet length based on tkeep of the incoming data stream
                    meta_tag_data_in.packet_len <= meta_tag_data_in.packet_len + $countones(axis_host_networking_rx.tkeep);

                    // Move to the next state based on whether the current data chunk is also the last one
                    if(axis_host_networking_rx.tlast) begin
                        reception_state <= SUBMIT_META_TAG_TO_FIFO;

                        // We're no longer ready to accept a new data stream
                        reception_fsm_ready <= 1'b0;
                    end else begin
                        reception_state <= RECEIVE_STREAM_CHUNK;
                    end
                end
            end

            // State to submit the prepared meta tag to the meta tag FIFO
            SUBMIT_META_TAG_TO_FIFO: begin
                // Set the valid signal to submit the meta tag to the FIFO
                meta_tag_valid_in <= 1'b1;

                // Move to the next state to wait for acceptance of the meta tag by the FIFO
                reception_state <= WAIT_FOR_META_TAG_ACCEPTANCE;
            end

            // State to wait for acceptance of the meta tag by the FIFO
            WAIT_FOR_META_TAG_ACCEPTANCE: begin
                // Check whether the FIFO has accepted the meta tag
                if(meta_tag_ready_out) begin

                    // Reset the valid signal for submission of a meta tag to the FIFO
                    meta_tag_valid_in <= 1'b0;

                    // Move back to the idle state to wait for a new data stream
                    reception_state <= RECEIVE_IDLE;

                    // We're ready to accept a new data stream
                    reception_fsm_ready <= 1'b1;
                end
            end
        endcase
    end
end


////////////////////////////////////////////////////////////////////////////////
//
// SECTION 4: Release FSM to merge the data stream and meta tags and issue DMA commands
//
////////////////////////////////////////////////////////////////////////////////

// ----------------------------------------------------------------------------
// Definition of the states of the release FSM
// ----------------------------------------------------------------------------

typedef enum logic [3:0] {
    RELEASE_IDLE = 0,
    WAIT_FOR_DMA_CMD_ACCEPTANCE = 1,
    TRANSMIT_FIRST_CHUNK = 2,
    TRANSMIT_NEXT_CHUNK = 3,
    TRANSMIT_LAST_CHUNK = 4,
    WAIT_FINAL_TRANSMISSION = 5
} ReleaseFSMState;

// ----------------------------------------------------------------------------
// Definition of the signals used in the release FSM
// ----------------------------------------------------------------------------

// State variable for the release FSM
ReleaseFSMState release_state;

// Signal for kicking off the merge IP
logic merge_start;

// Signal for the meta tag remainder if merging
logic [31:0] stream_remainder_data;
logic [63:0] stream_remainder_keep;

// Counter for DMA'd packets to the host for managing the IRQ coalescing
logic [31:0] dma_packet_counter;

// Clock counter for time-based IRQs if no packets are being received
logic [31:0] dma_time_counter;


// Signal for dma_packet_counter-based IRQ notification
logic dma_packet_counter_irq_trigger;
logic dma_time_counter_irq_trigger;
logic dma_time_threshold_crossed;


// ----------------------------------------------------------------------------
// Clock counter logic for time-based IRQs
// ----------------------------------------------------------------------------
always_ff @(posedge aclk) begin
    if(!aresetn) begin
        dma_time_counter <= 32'd0;
        // dma_time_counter_irq_trigger <= 1'b0;
    end else begin
        // Reset the timer if we see a valid tlast of a forwarded packet. Otherwise count up.
        if(axis_host_send[0].tvalid && axis_host_send[0].tlast && axis_host_send[0].tready) begin
            dma_time_counter <= 32'd0;
        end else begin
            dma_time_counter <= dma_time_counter + 1;
        end
    end
end


always_ff @(posedge aclk) begin
    if(!aresetn) begin
        dma_time_counter_irq_trigger <= 1'b0;
        dma_time_threshold_crossed <= 1'b0;
    end else begin
        if(!dma_time_threshold_crossed) begin
            // Generally: Trigger not raised
            dma_time_counter_irq_trigger <= 1'b0;

            // Check if we have crossed the threshold now
            if(dma_time_counter >= host_networking_irq_timeout) begin
                dma_time_threshold_crossed <= 1'b1;
                dma_time_counter_irq_trigger <= 1'b1;
            end
        end else begin
            // Reset the trigger
            dma_time_counter_irq_trigger <= 1'b0;

            // Wait until a packet has been sent to reset the threshold crossing flag
            if(dma_time_counter == 0) begin
                dma_time_threshold_crossed <= 1'b0;
            end
        end
    end
end

// Assign the final IRQ notification signal based on both triggers
assign notify.valid = (dma_packet_counter_irq_trigger || dma_time_counter_irq_trigger) && host_networking_active; // We only want to trigger IRQs if the control setup has been done (base address of the packet buffers has been set)


// ----------------------------------------------------------------------------
// FF-logic for the FSM
// ----------------------------------------------------------------------------

always_ff @(posedge aclk) begin
    if(!aresetn) begin

        // Synchronous reset: Move to idle state and don't start the merge IP
        merge_start <= 1'b0;
        release_state <= RELEASE_IDLE;

        // Reset the DMA command valid signal
        sq_wr.valid <= 1'b0;

        // Reset the stream remainder
        stream_remainder_data <= 0;
        stream_remainder_keep <= 0;

        // Reset all the signals for the merged data stream
        axis_host_send[0].tvalid <= 1'b0;
        axis_host_send[0].tdata <= 0;
        axis_host_send[0].tkeep <= 0;
        axis_host_send[0].tlast <= 0;

        // Reset the ready signals for the FIFOs
        data_stream_ready_in <= 1'b0;
        meta_tag_ready_in <= 1'b0;

        // Reset the packet counter for IRQ coalescing
        dma_packet_counter <= 32'd0;

        // Reset the interrupt notification signal
        dma_packet_counter_irq_trigger <= 1'b0;

    end else begin

        // FSM: Case-conditional for the release_state
        case(release_state)

            // Idle state: Wait for either a valid data stream chunk or a valid meta tag
            RELEASE_IDLE: begin
                // Reset the ready signal for the meta tag FIFOs
                meta_tag_ready_in <= 1'b0;

                // Reset the stream remainder
                stream_remainder_data <= 0;
                stream_remainder_keep <= 0;

                // Reset the ready-signals for the FIFOs
                data_stream_ready_in <= 1'b0;
                meta_tag_ready_in <= 1'b0;

                // Start to operate if both data and meta tag are ready for sending DMA commands
                if(data_stream_valid_out && meta_tag_valid_out) begin
                    // Move to the send state to wait if the DMA-command is accepted by the XDMA engine
                    release_state <= WAIT_FOR_DMA_CMD_ACCEPTANCE;

                    // Trigger the transmission of the DMA command to the XDMA engine
                    sq_wr.valid <= 1'b1;
                    sq_wr_vaddr_value <= host_networking_buff_vaddr + (host_networking_ring_tail * host_networking_buff_stride);

                    // Count up the current ring position to be able to address the correct buffer for the next packet
                    if(host_networking_ring_tail == (host_networking_ring_size - 1)) begin
                        host_networking_ring_tail <= 0;
                    end else begin
                        host_networking_ring_tail <= host_networking_ring_tail + 1;
                    end


                    // Increment the DMA packet counter for IRQ coalescing (wrap around at threshold)
                    if(dma_packet_counter == host_networking_irq_coalesce) begin
                        dma_packet_counter <= 32'd0;

                        // Start the interrupt notification
                        dma_packet_counter_irq_trigger <= 1'b1;
                    end else begin
                        dma_packet_counter <= dma_packet_counter + 1;
                        dma_packet_counter_irq_trigger <= 1'b0;
                    end
                end
            end

            // State to wait for acceptance of the DMA command by the XDMA engine
            WAIT_FOR_DMA_CMD_ACCEPTANCE: begin
                // Anyways: Take back the interrupt notification signal
                dma_packet_counter_irq_trigger <= 1'b0;

                if(sq_wr.ready) begin
                    // Reset the DMA command valid signal
                    sq_wr.valid <= 1'b0;

                    // Set the release signals for the DATA and the META-Fifo
                    meta_tag_ready_in <= 1'b1;
                    data_stream_ready_in <= 1'b1;

                    // Go to the state where we can deal with the transmission of the first data chunk to the host
                    release_state <= TRANSMIT_FIRST_CHUNK;
                end
            end

            // State for transmitting the first chunk after having set the release signal for the FIFO
            TRANSMIT_FIRST_CHUNK: begin
                // Stop release from the meta tag FIFO anyways, there is only one entry per merged packet
                meta_tag_ready_in <= 1'b0;

                // Setup the first merge step and check the fill level:
                if(data_stream_last_out) begin
                    // What if the original data stream only consisted of one chunk?
                    if($countones(data_stream_keep_out) > 60) begin
                        // With the added meta-tag, this would exceed 64 bytes -> Need to split the data stream into two chunks
                        axis_host_send[0].tdata [31:0] <= meta_tag_data_out; // First 32 bits are the meta tag
                        axis_host_send[0].tdata [511:32] <= data_stream_data_out [479:0]; // Remaining 480 bits are the first 480 bits of the data stream
                        axis_host_send[0].tkeep <= 64'hffffffffffffffff;
                        axis_host_send[0].tlast <= 1'b0;
                        axis_host_send[0].tvalid <= 1'b1;

                        // Save the remainder for the next (and last) chunk
                        stream_remainder_data <= data_stream_data_out[511:480];
                        if($countones(data_stream_keep_out) < 64) begin
                            stream_remainder_keep <= ((64'd1 << (64 - $countones(data_stream_keep_out)))-1); // Shift the keep bits and add the 4 bits for the meta tag
                        end else begin
                            stream_remainder_keep <= 64'hf;
                        end  // Shift the keep bits and add the 4 bits for the meta tag

                        // Release the data chunk and the meta tag from their respective FIFOs
                        data_stream_ready_in <= 1'b1;

                        // Move to the next state to transmit the last chunk
                        release_state <= TRANSMIT_LAST_CHUNK;
                    end else begin
                        // Hooray, the meta tag fits into the first chunk -> Just send it out
                        axis_host_send[0].tdata [31:0] <= meta_tag_data_out; // First 32 bits are the meta tag
                        axis_host_send[0].tdata [511:32] <= data_stream_data_out [479:0]; // Remaining 480 bits are the first 480 bits of the data stream
                        axis_host_send[0].tkeep <= (data_stream_keep_out << 4) | 64'h000000000000000f; // Shift the keep bits and add the 4 bits for the meta tag
                        axis_host_send[0].tlast <= 1;
                        axis_host_send[0].tvalid <= 1'b1;

                        // Release the data chunk and the meta tag from their respective FIFOs
                        data_stream_ready_in <= 1'b1;

                        // Move to the final state to wait for the finished transmission of the merged packet
                        release_state <= WAIT_FINAL_TRANSMISSION;
                    end
                end else begin
                    // Normal case: Not yet the last chunk of the data stream to be released -> Merge in and move on
                    axis_host_send[0].tdata [31:0] <= meta_tag_data_out; // First 32 bits are the meta tag
                    axis_host_send[0].tdata [511:32] <= data_stream_data_out [479:0]; // Remaining 480 bits are the first 480 bits of the data stream
                    axis_host_send[0].tkeep <= 64'hffffffffffffffff;
                    axis_host_send[0].tlast <= 1'b0;
                    axis_host_send[0].tvalid <= 1'b1;

                    // Save the remainder for the next chunk
                    stream_remainder_data <= data_stream_data_out[511:480];
                    stream_remainder_keep <= 64'h000000000000000f; // Carry on the 4 bits for the meta tag

                    // Release the data chunk and the meta tag from their respective FIFOs
                    data_stream_ready_in <= 1'b1;

                    // Move to the next state to continue merging the data stream and meta tag
                    release_state <= TRANSMIT_NEXT_CHUNK;
                end
            end

            // State to transmit the next chunk of the merged data stream and meta tag
            TRANSMIT_NEXT_CHUNK: begin

                // Check if the previous chunk has been accepted by the host interface
                if(axis_host_send[0].tready) begin
                    // Repeat action from above: Check the next fetched data chunk from the FIFO.
                    if(data_stream_last_out) begin
                        // What if the original data stream only consisted of one chunk?
                        if($countones(data_stream_keep_out) > 60) begin
                            // With the added meta-tag, this would exceed 64 bytes -> Need to split the data stream into two chunks
                            axis_host_send[0].tdata [31:0] <= stream_remainder_data; // First 32 bits are the meta tag
                            axis_host_send[0].tdata [511:32] <= data_stream_data_out [479:0]; // Remaining 480 bits are the first 480 bits of the data stream
                            axis_host_send[0].tkeep <= 64'hffffffffffffffff;
                            axis_host_send[0].tlast <= 1'b0;
                            axis_host_send[0].tvalid <= 1'b1;

                            // Save the remainder for the next (and last) chunk
                            stream_remainder_data <= data_stream_data_out[511:480];
                            if($countones(data_stream_keep_out) < 64) begin
                                stream_remainder_keep <= ((64'd1 << (64 - $countones(data_stream_keep_out)))-1); // Shift the keep bits and add the 4 bits for the meta tag
                            end else begin
                                stream_remainder_keep <= 64'hf;
                            end

                            // Release the data chunk and the meta tag from their respective FIFOs
                            data_stream_ready_in <= 1'b1;

                            // Move to the next state to transmit the last chunk
                            release_state <= TRANSMIT_LAST_CHUNK;
                        end else begin
                            // Hooray, the meta tag fits into the first chunk -> Just send it out
                            axis_host_send[0].tdata [31:0] <= stream_remainder_data; // First 32 bits are the meta tag
                            axis_host_send[0].tdata [511:32] <= data_stream_data_out [479:0]; // Remaining 480 bits are the first 480 bits of the data stream
                            axis_host_send[0].tkeep <= (data_stream_keep_out << 4) | 64'h000000000000000f; // Shift the keep bits and add the 4 bits for the meta tag
                            axis_host_send[0].tlast <= 1;
                            axis_host_send[0].tvalid <= 1'b1;

                            // Release the data chunk and the meta tag from their respective FIFOs
                            data_stream_ready_in <= 1'b1;

                            // Move to the final state to wait for the finished transmission of the merged packet
                            release_state <= WAIT_FINAL_TRANSMISSION;
                        end
                    end else begin
                        // Normal case: Not yet the last chunk of the data stream to be released -> Merge in and move on
                        axis_host_send[0].tdata [31:0] <= stream_remainder_data; // First 32 bits are the meta tag
                        axis_host_send[0].tdata [511:32] <= data_stream_data_out [479:0]; // Remaining 480 bits are the first 480 bits of the data stream
                        axis_host_send[0].tkeep <= 64'hffffffffffffffff;
                        axis_host_send[0].tlast <= 1'b0;
                        axis_host_send[0].tvalid <= 1'b1;

                        // Save the remainder for the next chunk
                        stream_remainder_data <= data_stream_data_out[511:480];
                        stream_remainder_keep <= 64'h000000000000000f; // Carry on the 4 bits for the meta tag

                        // Release the data chunk and the meta tag from their respective FIFOs
                        data_stream_ready_in <= 1'b1;

                        // Move to the next state to continue merging the data stream and meta tag
                        release_state <= TRANSMIT_NEXT_CHUNK;
                    end

                end else begin
                    // Wait, but don't release further chunks from the data stream FIFO
                    data_stream_ready_in <= 1'b0;

                    // Remain in this state
                    release_state <= TRANSMIT_NEXT_CHUNK;
                end
            end

            // State to transmit the last chunk of the merged data stream
            TRANSMIT_LAST_CHUNK: begin
                // Stop release from both FIFOs anyways
                meta_tag_ready_in <= 1'b0;
                data_stream_ready_in <= 1'b0;

                // Check if the previous chunk has been accepted by the host interface
                if(axis_host_send[0].tready) begin
                    axis_host_send[0].tdata [31:0] <= stream_remainder_data; // Remaining bits are the remainder of the data stream
                    axis_host_send[0].tkeep <= stream_remainder_keep;
                    axis_host_send[0].tlast <= 1'b1;
                    axis_host_send[0].tvalid <= 1'b1;

                    // Move to the final state to wait for the finished transmission of the merged packet
                    release_state <= WAIT_FINAL_TRANSMISSION;
                end
            end

            // State to wait for the final transmission of the merged data stream
            WAIT_FINAL_TRANSMISSION: begin
                // Just wait until the last chunk has been accepted by the host interface
                if(axis_host_send[0].tready) begin
                    // Reset the host interface signals
                    axis_host_send[0].tvalid <= 1'b0;
                    axis_host_send[0].tdata <= 0;
                    axis_host_send[0].tkeep <= 0;
                    axis_host_send[0].tlast <= 0;

                    // Reset the remainder signals
                    stream_remainder_data <= 0;
                    stream_remainder_keep <= 0;

                    // Move back to the idle state to wait for the next data stream and meta tag
                    release_state <= RELEASE_IDLE;
                end
            end

        endcase
    end
end

// Implement the packet length counter for this FIFO - we count AXI beats. Reset with tlast.
always_ff @(posedge aclk) begin
    if(!aresetn) begin
        packet_length_in_host_send <= 0;
    end else begin
        if(axis_host_send[0].tvalid && axis_host_send[0].tready) begin
            if(axis_host_send[0].tlast) begin
                packet_length_in_host_send <= 0;
            end else begin
                packet_length_in_host_send <= packet_length_in_host_send + 1;
            end
        end
    end
end


////////////////////////////////////////////////////////////////////////////////
//
// SECTION 5: Combinatorial assignment missing signals
//
////////////////////////////////////////////////////////////////////////////////

logic [47:0] sq_wr_vaddr_value;

// Assign the data signal of the DMA command
assign sq_wr.data.last = 1'b1;
assign sq_wr.data.pid = host_networking_pid;
assign sq_wr.data.vaddr = sq_wr_vaddr_value;                // Base address + current ring position (optimized with shift since stride is 64 bytes)
assign sq_wr.data.len = meta_tag_data_out.packet_len + 4;   // Length of the packet + 4 bytes for the meta tag to be merged into the data stream
assign sq_wr.data.strm = STRM_HOST;
assign sq_wr.data.opcode = LOCAL_WRITE;
assign sq_wr.data.mode = 0;
assign sq_wr.data.rdma = 0;
assign sq_wr.data.vfid = 0;
assign sq_wr.data.actv = 1;
assign sq_wr.data.host = 0;
assign sq_wr.data.offs = 0;
assign sq_wr.data.rsrvd = 0;

// Assign the TX-path for outgoing packets
`AXISR_ASSIGN(axis_host_recv[0], axis_host_networking_tx)


// For debugging purposes: Check if axis_host_networking_tx is ever firing
logic [31:0] tx_fire_counter;
logic [31:0] tx_valid_counter;

always_ff @(posedge aclk) begin
    if(!aresetn) begin
        tx_fire_counter <= 32'd0;
        tx_valid_counter <= 32'd0;
    end else begin
        if(axis_host_networking_tx.tvalid && axis_host_networking_tx.tready) begin
            tx_fire_counter <= tx_fire_counter + 1;
        end

        if(axis_host_networking_tx.tvalid) begin
            tx_valid_counter <= tx_valid_counter + 1;
        end
    end
end


////////////////////////////////////////////////////////////////////////////////
//
// SECTION 6: Raising interrupts when irq_coalesce threshold is met
//
////////////////////////////////////////////////////////////////////////////////

// IRQ valid is already handled in the release FSM based on the dma_packet_counter.
assign notify.data.value = 32'd6;
assign notify.data.pid = host_networking_pid;

endmodule
