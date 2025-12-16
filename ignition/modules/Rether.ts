import { buildModule } from "@nomicfoundation/hardhat-ignition/modules";

export default buildModule("RetherModule", (m) => {
  const rether = m.contract("Rether");

  m.call(rether, "decimals");

  return { rether };
});
