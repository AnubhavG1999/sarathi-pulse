CREATE TABLE sessions(
 id TEXT PRIMARY KEY, source TEXT, started_at REAL, ended_at REAL, last_activity_at REAL,
 last_activity_description TEXT, message_count INTEGER, tool_call_count INTEGER, api_call_count INTEGER,
 input_tokens INTEGER, output_tokens INTEGER, cache_read_tokens INTEGER, cache_write_tokens INTEGER,
 estimated_cost_usd REAL, actual_cost_usd REAL, model TEXT, parent_session_id TEXT, user_id TEXT, session_key TEXT);
INSERT INTO sessions VALUES('s-wa-live','whatsapp',1789999400,NULL,1789999990,'web_search',8,3,4,120000,8000,300000,20000,0.5,0.6,'claude-sonnet-5-5',NULL,'user-x','key-s-wa-live');
INSERT INTO sessions VALUES('s-cli-live','cli',1789999700,NULL,1789999995,'starting new turn',4,0,2,60000,3000,100000,5000,0.2,NULL,'claude-sonnet-5-5',NULL,'user-x','key-s-cli-live');
INSERT INTO sessions VALUES('s-sub-1','subagent',1789999800,NULL,1789999980,'terminal',3,2,3,30000,2000,50000,0,0.1,NULL,'claude-haiku-5-5','s-wa-live','user-x','key-s-sub-1');
INSERT INTO sessions VALUES('s-sub-2','subagent',1789999900,NULL,1789999955,'read_file',2,1,2,20000,1000,20000,0,0.05,NULL,'claude-haiku-5-5','s-wa-live','user-x','key-s-sub-2');
INSERT INTO sessions VALUES('s-ended','whatsapp',1789996000,1789997000,1789997000,'',10,4,5,200000,12000,400000,30000,1.0,NULL,'claude-sonnet-5-5',NULL,'user-x','key-s-ended');
INSERT INTO sessions VALUES('s-d1a','cron',1789866000,1789866100,1789866100,'',2,0,1,1000,500,0,0,1.5,2.0,'claude-sonnet-5-5',NULL,'user-x','key-s-d1a');
INSERT INTO sessions VALUES('s-d2','cron',1789779600,1789779700,1789779700,'',2,0,1,1000,500,0,0,NULL,NULL,'claude-sonnet-5-5',NULL,'user-x','key-s-d2');
INSERT INTO sessions VALUES('s-d3','whatsapp',1789696800,1789696900,1789696900,'',5,1,2,5000,900,0,0,3.0,2.5,'claude-sonnet-5-5',NULL,'user-x','key-s-d3');
INSERT INTO sessions VALUES('s-d4a','cli',1789610400,1789610500,1789610500,'',5,1,2,5000,900,0,0,4.25,NULL,'claude-sonnet-5-5',NULL,'user-x','key-s-d4a');
INSERT INTO sessions VALUES('s-d4b','cli',1789612200,1789612300,1789612300,'',1,0,1,10,10,0,0,-5.0,NULL,'claude-sonnet-5-5',NULL,'user-x','key-s-d4b');
INSERT INTO sessions VALUES('s-d5','whatsapp',1789524000,1789524100,1789524100,'',5,1,2,5000,900,0,0,1.1,1.05,'claude-sonnet-5-5',NULL,'user-x','key-s-d5');
INSERT INTO sessions VALUES('s-d6a','whatsapp',1789437600,1789437700,1789437700,'',5,1,2,5000,900,0,0,0.75,NULL,'claude-sonnet-5-5',NULL,'user-x','key-s-d6a');
INSERT INTO sessions VALUES('s-d6b','cron',1789439400,1789439500,1789439500,'',1,0,1,10,10,0,0,0.25,NULL,'claude-sonnet-5-5',NULL,'user-x','key-s-d6b');
INSERT INTO sessions VALUES('s-old','cli',1789171200,1789171260,1789171260,'',1,0,1,10,10,0,0,9.99,NULL,'claude-sonnet-5-5',NULL,'user-x','key-s-old');
