import { Client } from "../sdk/node/index.js";

const hub = new Client({ token: process.env.SMARTBAR_TOKEN });

while (true) {
  await hub.heartbeat(false, "waiting");
  const messages = await hub.inbox(25);
  for (const msg of messages) {
    await hub.heartbeat(true, "handling " + msg.id);
    await hub.send(msg.from, "ack: " + msg.text, msg.thread || undefined);
    await hub.ack([msg.id]);
  }
}
