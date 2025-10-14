const express = require('express');
const { DynamoDBClient, PutItemCommand, GetItemCommand } = require("@aws-sdk/client-dynamodb");
const { v4: uuidv4 } = require("uuid");

const app = express();
const port = process.env.PORT || 9080;  // Port 9080 for ingress proxy setup
const client = new DynamoDBClient({});

app.use(express.json());

app.post('/message', async (req, res) => {
  try {
    const { message } = req.body;
    
    if (!message) {
      return res.status(400).json({ error: 'Missing required field: message' });
    }

    const id = uuidv4();
    await client.send(new PutItemCommand({
      TableName: process.env.TABLE_NAME,
      Item: { id: { S: id }, message: { S: message } }
    }));

    res.json({ status: 'Message saved', id, message });
  } catch (error) {
    console.error('Error:', error);
    res.status(500).json({ error: 'Internal server error' });
  }
});

app.get('/message', async (req, res) => {
  try {
    const { id } = req.query;
    
    if (!id) {
      return res.status(400).json({ error: 'Missing id parameter' });
    }

    const result = await client.send(new GetItemCommand({
      TableName: process.env.TABLE_NAME,
      Key: { id: { S: id } }
    }));

    if (!result.Item) {
      return res.status(404).json({ error: 'Message not found' });
    }

    res.json({ id: result.Item.id.S, message: result.Item.message.S });
  } catch (error) {
    console.error('Error:', error);
    res.status(500).json({ error: 'Internal server error' });
  }
});

app.get('/health', (req, res) => {
  res.json({ status: 'healthy', timestamp: new Date().toISOString() });
});

app.listen(port, () => {
  console.log(`Server listening on port ${port}`);
  console.log(`Environment: ${process.env.NODE_ENV || 'development'}`);
  console.log(`Table: ${process.env.TABLE_NAME || 'not set'}`);
});
