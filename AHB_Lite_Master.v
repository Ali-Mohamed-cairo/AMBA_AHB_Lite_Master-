module AHB_Lite_Master #(
		parameter DATABUS_SIZE = 'd32,
				  ADDRBUS_SIZE = 'd32
	)(
		input  wire                     IDLE_NoReQ    , //This input signal from the stimulus generator is high if the master need the bus to keep IDLE.
		input  wire [3:0]               TransReQ      , //This input signal from the stimulus generator is to determine the required transaction configurations where: TransReQ[3] = HWRITE while TransReQ[2:0] = HBURST.
		input  wire [2:0]               TransSize     , //This input signal from the stimulus generator is to determine the required transaction size where: TransSize = HSIZE.
		input  wire [DATABUS_SIZE-1:0]  Data_To_Write , //This input signal from the stimulus generator is to determine the required transaction data where: Data_To_Write = HWDATA.
		input  wire [ADDRBUS_SIZE-1:0]  Slave_Address , //This input signal from the stimulus generator is to determine the aimed slave's address including the final destination/location inside this slave to read from or write to where: Data_To_Write = HADDR. 
		input  wire                     MasterBusy    , //This input signal from the stimulus generator is to indicate either the master is busy so hold the transaction or not so continue the transacton.
		input  wire                     HREADY        , //This input signal from the responding slave.
		input  wire                     HRESP         , //This input signal from the responding slave.
		input  wire                     HRESETn       , //This reset input signal.
		input  wire                     HCLK          , //This clocking input signal.
		input  wire [DATABUS_SIZE-1:0]  HRDATA        , //This input  signal from the responding slave holds the data which present in the requested location through HADDR inside the responding slave during read transaction.
		output reg  [DATABUS_SIZE-1:0]  HWDATA        , //This output signal from the AHB master holds the data which will be stored in the requested location through HADDR inside the responding slave during read transaction.
		output reg  [ADDRBUS_SIZE-1:0]  HADDR         , //This output signal from the AHB master holds the address which is feed through the Slave_Address port and required to store the data of HWDATA in or read from it its data and send it through HRDATA.
		output reg                      HWRITE        , //This output signal determines either the current transaction is write or read transaction to get the right response from the target slave, it's determined passed on TransReQ[3]. 
		output reg  [2:0]               HSIZE         , //This output signal determines the size of the transacton in bytes, it's determined passed on TransSize.
		output reg  [2:0]               HBURST        , //This output signal determines the type of the transacton (Single, INCR burst, INCR4 burst,..etc.), it's determined passed on TransReQ[2:0].
		output reg  [1:0]               HTRANS          //This output signal determines the relation between the current transaction and the previous one. So that it can be: IDLE (No transaction), NONSEQ(Single transaction or the first transaction of a burst), SEQ, BUSY (During burst but the master is busy now if MasterBusy = 2).  
	);
	
	//States
	localparam IDLE                     = 2'b00,
			   SINGLE_TRANS             = 2'b01,
			   BURST_TRANS_ADDR_PHASE   = 2'b10,
			   BURST_TRANS_DATA_PHASE   = 2'b11;
			   
	//Parameters
	localparam //For the HREADY signal
			   READY    = 1'b1  ,
			   //For the HBURST signal
			   SINGLE   = 3'b000,
			   INCR     = 3'b001,
			   INCR4    = 3'b011,
			   INCR8    = 3'b101,
			   INCR16   = 3'b111,
			   //For the HTRANS signal
			   BUSY     = 2'b01 ,
			   NONSEQ   = 2'b10 ,
			   SEQ      = 2'b11 ;
	
	reg  [DATABUS_SIZE-1:0] HRDATA_Reg          ;
	reg  [1:0]              Cu_State, Next_State; 
	reg  [4:0]              Counter_Init_Val    ;
	reg                     Count_Load          ;
	reg                     Count_Down          ;
	wire [4:0]              Counter_Val         ;
	wire                    Count_Zero_Flag     ;
	//Reset Synchronizer (Solving the Reset Domain Crossing(RDC))
	always @(posedge HCLK or negedge HRESETn) begin
		if(!HRESETn) begin
			HRESETnO <= 0;
		end
		else begin
			HRESETnO <= 1;
		end
	end
	
	Dn_Counter Counter(
		.IN      ( Counter_Init_Val ),  //The input bus whose value will be loaded when Load signal is high.
		.Load    ( Count_Load       ),  //The input signal which is high when it's required to load an input value @ IN bus to the counter.
		.Down    ( Count_Down       ),  //The input signal which is high to indicate the order to count down.
		.Clk     ( HCLK             ),  //Clock signal.
		.RSTn    ( HRESETnO         ),  //Active low asynchronous reset signal.
		.Counter ( Counter_Val      ),  //The output which carry the current counter value.
		.Low     ( Count_Zero_Flag  )   //This flag signal is high to indicate the counter reached 00.
	);
	
	//Counter initial value, Load signal, and Down signal logic
	always @(*) begin
		Counter_Init_Val = 5'd0;
		Count_Load       = 1'd0;
		Count_Down       = 1'd0; 
		case(Cu_State):
			IDLE: begin
				Counter_Init_Val = 5'd0;
				Count_Load       = 1'd1;
				Count_Down       = 1'd0;
			end
			SINGLE_TRANS: begin
				Counter_Init_Val = 5'd0;
				Count_Load       = 1'd1;
				Count_Down       = 1'd0;
			end
			BURST_TRANS_ADDR_PHASE: begin
				case(TransReQ[2:0])
					INCR   : Counter_Init_Val = 5'd2 ;
					INCR4  : Counter_Init_Val = 5'd3 ;
					INCR8  : Counter_Init_Val = 5'd7 ;
					INCR16 : Counter_Init_Val = 5'd15;
					default: Counter_Init_Val = 5'd0 ;
				endcase
				Count_Load       = 1'd1;
				Count_Down       = 1'd0;
			end
			BURST_TRANS_DATA_PHASE: begin
				Counter_Init_Val = 5'd0;
				Count_Load       = 1'd0;
				Count_Down       = ((HREADY == READY) && !(MasterBusy))? 1'd1: 1'd0;
			end
			default: begin
				Counter_Init_Val = 5'd0;
				Count_Load       = 1'd0;
				Count_Down       = 1'd0;
			end
		endcase
	end
	
	//Next state combinational logic
	always @(*) begin
		Next_State = IDLE;
		case(Cu_State)
			IDLE: begin
				if(!IDLE_NoReQ) begin
					if((TransReQ[2:0] == SINGLE)) begin
						Next_State = SINGLE_TRANS;
					end
					else if(!(MasterBusy)) begin
						Next_State = BURST_TRANS_ADDR_PHASE;
					end
					else begin
						Next_State = IDLE;
					end
				end
				else begin
					Next_State = IDLE;
				end
			end
			SINGLE_TRANS:begin
				if(!IDLE_NoReQ) begin
					if((TransReQ[2:0] != SINGLE)) begin
						Next_State = BURST_TRANS_ADDR_PHASE;
					end 
					else begin
						Next_State = SINGLE_TRANS;
					end
				end
				else begin
					Next_State = IDLE;
				end
			end
			BURST_TRANS_ADDR_PHASE:begin
				if(!Count_Zero_Flag) begin
					Next_State = BURST_TRANS_DATA_PHASE;
				end 
				else begin
					Next_State = BURST_TRANS_ADDR_PHASE;
				end
			end
			BURST_TRANS_DATA_PHASE:begin
				if(Count_Zero_Flag && !(IDLE_NoReQ)) begin
					if(TransReQ[2:0] == 0) begin
						Next_State = SINGLE_TRANS_ADDR_PHASE;
					end
					else
						Next_State = BURST_TRANS_ADDR_PHASE;
					end
				end
				else if(Count_Zero_Flag && IDLE_NoReQ) begin
					Next_State = IDLE;
				end
				else begin
					Next_State = BURST_TRANS_DATA_PHASE;
				end
			end
		endcase
	end
	
	//Current state combinational logic
	always @(posedge HCLK or negedge HRESETnO) begin
		if(!HRESETnO) begin
			Cu_State <= IDLE;
		end
		else begin
			if(HREADY || (Cu_State == IDLE)) begin
				if(!(MasterBusy) || (Next_State == BURST_TRANS_DATA_PHASE)) begin
					Cu_State <= Next_State;
				end
			end
		end
	end
	
	
	//Output logic
	
		//Input HRDATA bus logic
	always @(posedge HCLK or negedge HRESETnO) begin
		if(!HRESETnO) begin
			HRDATA_Reg <= 'd0;
		end
		else if(HREADY || (Cu_State == IDLE)) begin
			if(!(MasterBusy)) begin
				HRDATA_Reg <= HRDATA;
			end
		end
	end
		//Slave Address bus logic
	always @(posedge HCLK or negedge HRESETnO) begin
		if(!HRESETnO) begin
			HADDR  <= 'd0;
		end
		else if(HREADY || (Cu_State == IDLE)) begin
			if(!(MasterBusy)) begin
				if(Cu_State != BURST_TRANS_DATA_PHASE) //Cu_State == IDLE | SINGLE_TRANS | BURST_TRANS_ADDR_PHASE             
					HADDR  <= Slave_Address;            
				end                                     
				else begin                                    
					HADDR  <= HADDR + (HSIZE << 1);
				end
			end
		end
	end
	
		//Output Data bus logic
	always @(posedge HCLK or negedge HRESETnO) begin
		if(!HRESETnO) begin
			HWDATA <= 'd0;
		end
		else if(HREADY || (Cu_State == IDLE)) begin
			if(!(MasterBusy)) begin
				HWDATA <= Data_To_Write;
			end
		end
	end
	
		//Output Transfer Type bus logic
	always @(posedge HCLK or negedge HRESETnO) begin
		if(!HRESETnO) begin
			HTRANS <= 2'd0 ;
		end
		else if(HREADY || (Cu_State == IDLE)) begin
			if(!(MasterBusy)) begin
				if(Cu_State == IDLE) begin
					HTRANS <= IDLE;
				end
				else if((Cu_State == SINGLE_TRANS) || (Cu_State == BURST_TRANS_ADDR_PHASE)) begin
					HTRANS <= NONSEQ;
				end
				else if(Cu_State == BURST_TRANS_DATA_PHASE) begin
					HTRANS <= SEQ;
				end
			end
		end
	end
	
		//Output Burst Type bus logic
	always @(posedge HCLK or negedge HRESETnO) begin
		if(!HRESETnO) begin
			HBURST <= 3'd0 ;
		end
		else if(HREADY || (Cu_State == IDLE)) begin
			if(!(MasterBusy) && (Cu_State != BURST_TRANS_DATA_PHASE)) begin
				HBURST <= TransReQ[2:0];
			end
		end
	end
	
		//Output HSIZE logic
	always @(posedge HCLK or negedge HRESETnO) begin
		if(!HRESETnO) begin
			HSIZE <= 3'd0 ;
		end
		else if(HREADY || (Cu_State == IDLE)) begin 
			if(!(MasterBusy) && (Cu_State != BURST_TRANS_DATA_PHASE)) begin
				HSIZE <= TransSize;
			end
		end
	end
		
		//Output HWRITE signal logic
	always @(posedge HCLK or negedge HRESETnO) begin
		if(!HRESETnO) begin
			HWRITE <= 1'd0 ;
		end
		else if(HREADY || (Cu_State == IDLE)) begin
			if(!(MasterBusy) && (Cu_State != BURST_TRANS_DATA_PHASE)) begin
				HWRITE <= TransReQ[3];
			end
		end
	end
	
endmodule