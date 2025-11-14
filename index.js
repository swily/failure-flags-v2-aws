const {
  DynamoDBClient,
  PutItemCommand,
  GetItemCommand,
} = require("@aws-sdk/client-dynamodb");
const { v4: uuidv4 } = require("uuid");
// const gremlin = require('@gremlin/failure-flags');

const client = new DynamoDBClient({});

// // Custom behavior: latency + data (no exception throwing)
// const customBehavior = async (experiments, dataPrototype) => {
//   await gremlin.effect.latency(experiments);
//   return gremlin.effect.data(experiments, dataPrototype);
// };

exports.handler = async (event) => {
  // Track the time a successful request takes
  start = Date.now();
  const TABLE_NAME = process.env.TABLE_NAME;

  const validateRequestFields = (body, requiredFields) => {
    const missing = requiredFields.filter((field) => !body?.[field]);
    return missing.length
      ? {
          statusCode: 400,
          body: JSON.stringify({ error: `Missing: ${missing.join(", ")}` }),
        }
      : null;
  };

  try {
    if (event.httpMethod === "POST") {
      const body = JSON.parse(event.body || "{}");
      const { message } = body;
      console.log("Received POST request with body:", body);
      console.log(event);

      requestInvalid = validateRequestFields(body, ["message"]);
      if (requestInvalid) return requestInvalid;

      // Temporarily disabled to test if Extension initializes
      // let response = {
      //   statusCode: 200,
      //   headers: {'Content-Type': 'application/json'},
      //   body: {}
      // };
      
      // response = await gremlin.invokeFailureFlag({
      //   name: "custom-http-response",
      //   labels: {
      //     method: event.httpMethod,
      //     path: event.path,
      //     operation: "post-message"
      //   },
      //   dataPrototype: response,
      //   behavior: customBehavior
      // });

      // if (response.statusCode !== 200) {
      //   console.log("Failure flag triggered - returning custom response:", response);
      //   return {
      //     statusCode: response.statusCode,
      //     headers: response.headers || {'Content-Type': 'application/json'},
      //     body: typeof response.body === 'string' ? response.body : JSON.stringify(response.body)
      //   };
      // }

      const id = uuidv4();
      const putParams = {
        TableName: TABLE_NAME,
        Item: {
          id: { S: id },
          message: { S: message },
        },
      };

      await client.send(new PutItemCommand(putParams));
      return {
        statusCode: 200,
        body: JSON.stringify({
          status: `Message saved. Use ID ${id} to GET message:${message}`,
          id: `${id}`,
          processingTime: Date.now() - start,
          timestamp: event.requestContext.time,
        }),
      };
    } else if (event.httpMethod === "GET") {

      // Temporarily disabled
      // let response = {
      //   statusCode: 200,
      //   headers: {'Content-Type': 'application/json'},
      //   body: {}
      // };
      
      // response = await gremlin.invokeFailureFlag({
      //   name: "custom-http-response",
      //   labels: {
      //     method: event.httpMethod,
      //     path: event.path,
      //     operation: "get-message"
      //   },
      //   dataPrototype: response,
      //   behavior: customBehavior
      // });

      // if (response.statusCode !== 200) {
      //   console.log("Failure flag triggered on GET - returning custom response:", response);
      //   return {
      //     statusCode: response.statusCode,
      //     headers: response.headers || {'Content-Type': 'application/json'},
      //     body: typeof response.body === 'string' ? response.body : JSON.stringify(response.body)
      //   };
      // }

      const id = event.queryStringParameters?.id;

      if (!id) {
        return {
          statusCode: 400,
          body: JSON.stringify({ error: "Missing 'id' query parameter" }),
        };
      }

      const getParams = {
        TableName: TABLE_NAME,
        Key: {
          id: { S: id },
        },
      };
;

      const result = await client.send(new GetItemCommand(getParams));
      
      console.log("GetItem result:", result);
      if (!result.Item) {
        return {
          statusCode: 404,
          body: JSON.stringify({ error: "Message not found" }),
        };
      }

      return {
        statusCode: 200,
        body: JSON.stringify({
          id,
          message: result.Item.message.S,
        }),
      };
    }

    return {
      statusCode: 405,
      body: JSON.stringify({ error: "Method not allowed" }),
    };
  } catch (err) {
    return {
      statusCode: 500,
      body: JSON.stringify({ error: err.message }),
    };
  }
};
